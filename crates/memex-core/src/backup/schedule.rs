//! Backup schedules (Spec #197 R28-R34, R52; architecture D1, D2).
//!
//! The schedule types and their JSON shape. The due rule is pinned by the
//! shared table `app/test/fixtures/backup/schedule_cases.json`.

use chrono::{DateTime, Datelike, Duration, NaiveDate};
use serde::{de, Deserialize, Deserializer, Serialize, Serializer};

use super::state::DestinationState;
use crate::Clock;

/// The hour counts an `every_hours` schedule may use (R28).
pub const EVERY_HOURS: [u8; 8] = [1, 2, 3, 4, 6, 8, 12, 24];

/// A failed destination tries again this long after its last attempt (R31).
/// A last attempt after now (the clock went back) retries at once; the shared
/// table pins the full rule.
pub const RETRY_AFTER_MS: i64 = 3_600_000;

/// When a destination backs up automatically (R28, R52):
/// `{"kind":"off"}`, `{"kind":"every_hours","hours":N}`,
/// `{"kind":"daily","at":"HH:MM"}` or
/// `{"kind":"weekly","day":"mon".."sun","at":"HH:MM"}`.
/// A key the shape does not list (`{"kind":"daily","at":"03:00","day":"mon"}`,
/// `{"kind":"off","hours":6}`) is rejected when read.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", from = "ScheduleJson")]
pub enum Schedule {
    /// Only "back up now".
    Off,
    /// Every `hours` hours after the last success; `hours` is one of
    /// [`EVERY_HOURS`]; any other count is rejected when read.
    EveryHours { hours: u8 },
    /// Every day at `at` in the runner's time zone.
    Daily { at: WallTime },
    /// Every `day` at `at` in the runner's time zone.
    Weekly { day: Weekday, at: WallTime },
}

/// What [`Schedule`] is read through. `Off {}` is a struct variant so that
/// `deny_unknown_fields` also rejects `{"kind":"off","hours":6}`; serde lets a
/// unit variant of an internally tagged enum carry any other key.
#[derive(Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
enum ScheduleJson {
    Off {},
    EveryHours {
        #[serde(deserialize_with = "every_hours")]
        hours: u8,
    },
    Daily {
        at: WallTime,
    },
    Weekly {
        day: Weekday,
        at: WallTime,
    },
}

impl From<ScheduleJson> for Schedule {
    fn from(json: ScheduleJson) -> Self {
        match json {
            ScheduleJson::Off {} => Schedule::Off,
            ScheduleJson::EveryHours { hours } => Schedule::EveryHours { hours },
            ScheduleJson::Daily { at } => Schedule::Daily { at },
            ScheduleJson::Weekly { day, at } => Schedule::Weekly { day, at },
        }
    }
}

/// A wall-clock time of day, `HH:MM` on the wire (00:00 to 23:59).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct WallTime {
    hour: u8,
    minute: u8,
}

impl WallTime {
    /// `hour:minute`, or `None` unless `hour` < 24 and `minute` < 60.
    pub fn new(hour: u8, minute: u8) -> Option<Self> {
        (hour < 24 && minute < 60).then_some(WallTime { hour, minute })
    }

    /// Reads exactly `HH:MM`: two ASCII digits, a colon, two ASCII digits.
    fn parse(text: &str) -> Option<Self> {
        let b = text.as_bytes();
        if b.len() != 5 || b[2] != b':' {
            return None;
        }
        let digits = [b[0], b[1], b[3], b[4]];
        if !digits.iter().all(u8::is_ascii_digit) {
            return None;
        }
        let [h1, h2, m1, m2] = digits.map(|d| d - b'0');
        WallTime::new(h1 * 10 + h2, m1 * 10 + m2)
    }

    pub fn hour(self) -> u8 {
        self.hour
    }

    pub fn minute(self) -> u8 {
        self.minute
    }
}

impl Serialize for WallTime {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_str(&format!("{:02}:{:02}", self.hour, self.minute))
    }
}

impl<'de> Deserialize<'de> for WallTime {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let text = String::deserialize(deserializer)?;
        WallTime::parse(&text).ok_or_else(|| {
            de::Error::invalid_value(
                de::Unexpected::Str(&text),
                &"a wall time HH:MM, 00:00 to 23:59",
            )
        })
    }
}

/// Reads an `every_hours` count, rejecting one outside [`EVERY_HOURS`].
fn every_hours<'de, D: Deserializer<'de>>(deserializer: D) -> Result<u8, D::Error> {
    let hours = u8::deserialize(deserializer)?;
    if EVERY_HOURS.contains(&hours) {
        Ok(hours)
    } else {
        Err(de::Error::invalid_value(
            de::Unexpected::Unsigned(u64::from(hours)),
            &"one of 1, 2, 3, 4, 6, 8, 12, 24",
        ))
    }
}

/// A day of the week, `mon`..`sun` on the wire.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Weekday {
    Mon,
    Tue,
    Wed,
    Thu,
    Fri,
    Sat,
    Sun,
}

/// What a destination's schedule says at the clock's now (R29-R33; D2).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Evaluation {
    /// A run should start now.
    pub due: bool,
    /// The last attempt failed and was not the last success's attempt (D30:
    /// it counts even when made before that success, after a clock-back).
    pub failure_pending: bool,
    /// The schedule's next run, or `None` for `off`.
    pub next_run_at: Option<i64>,
    /// When a pending failure is tried again, or `None`.
    pub retry_at: Option<i64>,
}

/// Evaluates `schedule` for a destination with history `state` at
/// `clock.now_ms()`; wall times become instants only through
/// `clock.utc_offset_at`. The shared table pins the rule.
pub fn evaluate(
    schedule: &Schedule,
    state: Option<&DestinationState>,
    clock: &dyn Clock,
) -> Evaluation {
    let now = clock.now_ms();
    // D30: an attempt before the last success (made after the clock went
    // back) is still pending; only an attempt at the success instant is not.
    let failure_pending = state.is_some_and(|s| {
        !SUCCESS_RESULTS.contains(&s.last_result.as_str())
            && s.last_success_at
                .is_none_or(|success| s.last_attempt_at != success)
    });
    let last_success = state.and_then(|s| s.last_success_at);

    let next_run_at = match *schedule {
        Schedule::Off => {
            return Evaluation {
                due: false,
                failure_pending,
                next_run_at: None,
                retry_at: None,
            }
        }
        Schedule::EveryHours { hours } => Some(match last_success {
            Some(success) if success <= now => success + i64::from(hours) * HOUR_MS,
            _ => now,
        }),
        Schedule::Daily { .. } | Schedule::Weekly { .. } => {
            match (last_slot_at_or_before(schedule, now, clock), last_success) {
                (Some(slot), None) => Some(slot),
                (Some(slot), Some(success)) if success < slot => Some(slot),
                (_, success) => first_slot_after(schedule, now.max(success.unwrap_or(now)), clock),
            }
        }
    };

    let retry_at = match state {
        Some(s) if failure_pending => Some(retry_at(schedule, s.last_attempt_at, now, clock)),
        _ => None,
    };
    let due = match retry_at {
        Some(retry) => now >= retry,
        None => next_run_at.is_some_and(|next| next <= now),
    };
    Evaluation {
        due,
        failure_pending,
        next_run_at,
        retry_at,
    }
}

const MINUTE_MS: i64 = 60_000;
const HOUR_MS: i64 = 3_600_000;
const DAY_MS: i64 = 86_400_000;

/// Local dates checked for a slot: the instant's own date plus 7, since a
/// weekly slot can be a week away.
const SLOT_SCAN_DAYS: i64 = 8;

/// How many wall minutes past a skipped (DST gap) wall time are searched.
const GAP_SCAN_MINUTES: i64 = 24 * 60;

/// The results that count as a success (D2); any other is a failure.
const SUCCESS_RESULTS: [&str; 2] = ["created", "unchanged"];

/// When a failed attempt at `attempt` is tried again (R31, D24). `off` never
/// calls this.
fn retry_at(schedule: &Schedule, attempt: i64, now: i64, clock: &dyn Clock) -> i64 {
    if attempt > now {
        return now;
    }
    let after_an_hour = attempt + RETRY_AFTER_MS;
    match schedule {
        Schedule::Daily { .. } | Schedule::Weekly { .. } => {
            first_slot_after(schedule, attempt, clock)
                .map_or(after_an_hour, |slot| slot.min(after_an_hour))
        }
        Schedule::Off | Schedule::EveryHours { .. } => after_an_hour,
    }
}

/// The greatest `daily` / `weekly` slot at or before `at_ms`; `None` for
/// `off` and `every_hours`.
pub fn last_slot_at_or_before(schedule: &Schedule, at_ms: i64, clock: &dyn Clock) -> Option<i64> {
    let today = local_date(at_ms, clock)?;
    (0..SLOT_SCAN_DAYS)
        .filter_map(|back| today.checked_sub_signed(Duration::days(back)))
        .filter_map(|date| slot_on(schedule, date, clock))
        .find(|&slot| slot <= at_ms)
}

/// The least `daily` / `weekly` slot strictly after `at_ms`; `None` for
/// `off` and `every_hours`.
pub fn first_slot_after(schedule: &Schedule, at_ms: i64, clock: &dyn Clock) -> Option<i64> {
    let today = local_date(at_ms, clock)?;
    (0..SLOT_SCAN_DAYS)
        .filter_map(|ahead| today.checked_add_signed(Duration::days(ahead)))
        .filter_map(|date| slot_on(schedule, date, clock))
        .find(|&slot| slot > at_ms)
}

/// The slot `schedule` has on local date `date`, or `None` when it has none
/// that day.
fn slot_on(schedule: &Schedule, date: NaiveDate, clock: &dyn Clock) -> Option<i64> {
    let at = match *schedule {
        Schedule::Daily { at } => at,
        Schedule::Weekly { day, at } if date.weekday() == day.to_chrono() => at,
        _ => return None,
    };
    let wall = date.and_hms_opt(u32::from(at.hour()), u32::from(at.minute()), 0)?;
    wall_to_instant(wall.and_utc().timestamp_millis(), clock)
}

/// The instant of wall time `n` (a local date and time read as if it were
/// UTC), per the table's `wall_time_to_instant` steps: the earliest instant
/// that shows it (DST overlap), or for a skipped wall time (DST gap) the
/// first valid minute after it.
fn wall_to_instant(n: i64, clock: &dyn Clock) -> Option<i64> {
    (0..=GAP_SCAN_MINUTES).find_map(|step| {
        let n = n + step * MINUTE_MS;
        [offset_ms(n - DAY_MS, clock), offset_ms(n + DAY_MS, clock)]
            .into_iter()
            .map(|o| n - o)
            .filter(|&t| offset_ms(t, clock) == n - t)
            .min()
    })
}

/// The local calendar date of instant `t` in the clock's zone, or `None`
/// when `t` (a persisted timestamp) is out of range.
fn local_date(t: i64, clock: &dyn Clock) -> Option<NaiveDate> {
    let local = t.checked_add(offset_ms(t, clock))?;
    DateTime::from_timestamp_millis(local).map(|d| d.date_naive())
}

/// The clock's UTC offset at instant `t`, in milliseconds.
fn offset_ms(t: i64, clock: &dyn Clock) -> i64 {
    i64::from(clock.utc_offset_at(t).local_minus_utc()) * 1000
}

impl Weekday {
    fn to_chrono(self) -> chrono::Weekday {
        match self {
            Weekday::Mon => chrono::Weekday::Mon,
            Weekday::Tue => chrono::Weekday::Tue,
            Weekday::Wed => chrono::Weekday::Wed,
            Weekday::Thu => chrono::Weekday::Thu,
            Weekday::Fri => chrono::Weekday::Fri,
            Weekday::Sat => chrono::Weekday::Sat,
            Weekday::Sun => chrono::Weekday::Sun,
        }
    }
}
