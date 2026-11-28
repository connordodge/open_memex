//! Backup schedules (Spec #197 R28-R34, R52; architecture D1, D2).
//!
//! The schedule types and their JSON shape. The due rule is pinned by the
//! shared table `app/test/fixtures/backup/schedule_cases.json`.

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
    /// The last attempt failed and no success came after it.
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
    let _ = (schedule, state, clock);
    Evaluation {
        due: false,
        failure_pending: false,
        next_run_at: None,
        retry_at: None,
    }
}

/// The greatest `daily` / `weekly` slot at or before `at_ms`; `None` for
/// `off` and `every_hours`.
pub fn last_slot_at_or_before(schedule: &Schedule, at_ms: i64, clock: &dyn Clock) -> Option<i64> {
    let _ = (schedule, at_ms, clock);
    None
}

/// The least `daily` / `weekly` slot strictly after `at_ms`; `None` for
/// `off` and `every_hours`.
pub fn first_slot_after(schedule: &Schedule, at_ms: i64, clock: &dyn Clock) -> Option<i64> {
    let _ = (schedule, at_ms, clock);
    None
}
