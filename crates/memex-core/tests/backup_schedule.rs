//! WI #201 (R1, Spec #197 R29-R33, TD6; architecture D1, D2, D24): schedule
//! evaluation in Rust. `evaluate`, `last_slot_at_or_before` and
//! `first_slot_after` against every row of the shared table
//! `app/test/fixtures/backup/schedule_cases.json`, plus hand-built cases for
//! each acceptance criterion. Wall time becomes an instant only through
//! `Clock::utc_offset_at`; the test clock replays a zone's transitions.

use std::fs;
use std::path::PathBuf;

use chrono::{FixedOffset, NaiveDate};
use memex_core::backup::schedule::{
    evaluate, first_slot_after, last_slot_at_or_before, Evaluation, Schedule, WallTime, Weekday,
    EVERY_HOURS, RETRY_AFTER_MS,
};
use memex_core::backup::state::DestinationState;
use memex_core::Clock;
use serde_json::Value;

const MIN_MS: i64 = 60_000;
const HOUR_MS: i64 = 3_600_000;
const DAY_MS: i64 = 86_400_000;

// ---------------------------------------------------------------------------
// Test seam: a clock with a fixed now and a zone's transition list.
// ---------------------------------------------------------------------------

/// A fixed `now_ms` and a zone given as `(from_ms, offset_minutes)`
/// transitions sorted by `from_ms`; the offset at `t` is that of the last
/// transition with `from_ms <= t`.
struct ZoneClock {
    now: i64,
    transitions: Vec<(i64, i32)>,
}

impl Clock for ZoneClock {
    fn now_ms(&self) -> i64 {
        self.now
    }

    fn utc_offset_at(&self, t: i64) -> FixedOffset {
        let minutes = self
            .transitions
            .iter()
            .rev()
            .find(|(from, _)| *from <= t)
            .map(|(_, minutes)| *minutes)
            .unwrap_or_else(|| panic!("the zone has no transition at or before {t}"));
        FixedOffset::east_opt(minutes * 60).expect("a valid offset")
    }
}

fn clock(now: i64, transitions: Vec<(i64, i32)>) -> ZoneClock {
    ZoneClock { now, transitions }
}

/// The unix ms of `y-mo-d h:mi` UTC.
fn utc(y: i32, mo: u32, d: u32, h: u32, mi: u32) -> i64 {
    NaiveDate::from_ymd_opt(y, mo, d)
        .and_then(|date| date.and_hms_opt(h, mi, 0))
        .expect("a valid UTC date and time")
        .and_utc()
        .timestamp_millis()
}

fn utc_zone() -> Vec<(i64, i32)> {
    vec![(0, 0)]
}

fn fixed_zone(offset_minutes: i32) -> Vec<(i64, i32)> {
    vec![(0, offset_minutes)]
}

/// Modelled on Europe/London 2026-2027: changes at 01:00 UTC on the last
/// Sunday of March and October.
fn london() -> Vec<(i64, i32)> {
    vec![
        (0, 0),
        (utc(2026, 3, 29, 1, 0), 60),
        (utc(2026, 10, 25, 1, 0), 0),
        (utc(2027, 3, 28, 1, 0), 60),
        (utc(2027, 10, 31, 1, 0), 0),
    ]
}

/// Modelled on America/New_York 2026-2027: changes at 02:00 local on the
/// second Sunday of March and the first Sunday of November.
fn new_york() -> Vec<(i64, i32)> {
    vec![
        (0, -300),
        (utc(2026, 3, 8, 7, 0), -240),
        (utc(2026, 11, 1, 6, 0), -300),
        (utc(2027, 3, 14, 7, 0), -240),
        (utc(2027, 11, 7, 6, 0), -300),
    ]
}

fn wall(hour: u8, minute: u8) -> WallTime {
    WallTime::new(hour, minute).expect("a valid wall time")
}

fn daily(hour: u8, minute: u8) -> Schedule {
    Schedule::Daily {
        at: wall(hour, minute),
    }
}

fn weekly(day: Weekday, hour: u8, minute: u8) -> Schedule {
    Schedule::Weekly {
        day,
        at: wall(hour, minute),
    }
}

fn every(hours: u8) -> Schedule {
    Schedule::EveryHours { hours }
}

fn ev(due: bool, failure_pending: bool, next: Option<i64>, retry: Option<i64>) -> Evaluation {
    Evaluation {
        due,
        failure_pending,
        next_run_at: next,
        retry_at: retry,
    }
}

/// A state whose last attempt at `at` succeeded with `result`.
fn succeeded(at: i64, result: &str) -> DestinationState {
    DestinationState {
        last_attempt_at: at,
        last_success_at: Some(at),
        last_result: result.to_string(),
        last_error: None,
        last_file: Some("notes-20260101T000000Z-01JCB7Q4M8V2X5N9R3T6W0YZAE.memex.zip".into()),
        last_file_created_at: Some(at),
        last_bytes: Some(48_213),
        last_fingerprint: Some("0f".repeat(32)),
    }
}

/// A state whose last attempt at `attempt` failed, after a success at
/// `success` (or none).
fn failed(attempt: i64, success: Option<i64>) -> DestinationState {
    DestinationState {
        last_attempt_at: attempt,
        last_success_at: success,
        last_result: "backup_failed".to_string(),
        last_error: Some("backup failed: an invented failure".to_string()),
        last_file: None,
        last_file_created_at: success,
        last_bytes: None,
        last_fingerprint: None,
    }
}

/// A state with an explicit attempt, success and result.
fn state(attempt: i64, success: Option<i64>, result: &str) -> DestinationState {
    DestinationState {
        last_result: result.to_string(),
        last_success_at: success,
        ..failed(attempt, success)
    }
}

fn eval_at(
    schedule: &Schedule,
    state: Option<&DestinationState>,
    now: i64,
    zone: Vec<(i64, i32)>,
) -> Evaluation {
    evaluate(schedule, state, &clock(now, zone))
}

// ---------------------------------------------------------------------------
// AC 1: every row of schedule_cases.json
// ---------------------------------------------------------------------------

fn table() -> Value {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../app/test/fixtures/backup/schedule_cases.json");
    let raw = fs::read_to_string(&path).unwrap_or_else(|e| panic!("read {}: {e}", path.display()));
    serde_json::from_str(&raw).unwrap_or_else(|e| panic!("schedule_cases.json: {e}"))
}

fn zone_of(table: &Value, name: &str) -> Vec<(i64, i32)> {
    let transitions = table["zones"][name]["transitions"]
        .as_array()
        .unwrap_or_else(|| panic!("zone {name} has transitions"));
    transitions
        .iter()
        .map(|t| {
            let from = t["from_ms"].as_i64().expect("from_ms");
            let minutes = t["offset_minutes"].as_i64().expect("offset_minutes");
            (
                from,
                i32::try_from(minutes).expect("offset_minutes fits i32"),
            )
        })
        .collect()
}

fn opt_ms(v: &Value, what: &str) -> Option<i64> {
    if v.is_null() {
        None
    } else {
        Some(
            v.as_i64()
                .unwrap_or_else(|| panic!("{what}: unix ms or null")),
        )
    }
}

#[test]
fn evaluate_matches_every_row_of_schedule_cases_json() {
    let t = table();
    let rows = t["cases"].as_array().expect("cases is an array");
    assert!(!rows.is_empty(), "schedule_cases.json has rows");
    for row in rows {
        let name = row["name"].as_str().expect("every row has a name");
        let zone = zone_of(&t, row["zone"].as_str().expect("zone"));
        let schedule: Schedule = serde_json::from_value(row["schedule"].clone())
            .unwrap_or_else(|e| panic!("{name}: schedule: {e}"));
        let state: Option<DestinationState> = if row["state"].is_null() {
            None
        } else {
            Some(
                serde_json::from_value(row["state"].clone())
                    .unwrap_or_else(|e| panic!("{name}: state: {e}")),
            )
        };
        let now = row["now"].as_i64().expect("now is unix ms");
        let e = &row["expected"];
        let want = ev(
            e["due"].as_bool().expect("expected.due"),
            e["failure_pending"]
                .as_bool()
                .expect("expected.failure_pending"),
            opt_ms(&e["next_run_at"], name),
            opt_ms(&e["retry_at"], name),
        );
        let got = evaluate(&schedule, state.as_ref(), &clock(now, zone));
        assert_eq!(got, want, "{}", name);
    }
}

#[test]
fn evaluate_reads_now_and_offsets_only_from_the_clock() {
    // Offsets no build machine runs in, so a chrono::Local or SystemClock
    // read gives a different answer.
    // -09:30: now 2026-11-25 12:00 UTC is 02:30 local; today's 00:00 is 09:30 UTC.
    let now = utc(2026, 11, 25, 12, 0);
    assert_eq!(
        eval_at(&daily(0, 0), None, now, fixed_zone(-570)),
        ev(true, false, Some(utc(2026, 11, 25, 9, 30)), None),
    );
    // +13:45: now 2026-11-25 12:00 UTC is 11-26 01:45 local; 11-26 00:00
    // local is 11-25 10:15 UTC.
    assert_eq!(
        eval_at(&daily(0, 0), None, now, fixed_zone(825)),
        ev(true, false, Some(utc(2026, 11, 25, 10, 15)), None),
    );
    // every_hours with no history runs at the clock's now.
    let other_now = utc(2027, 2, 3, 4, 5) + 6;
    assert_eq!(
        eval_at(&every(6), None, other_now, utc_zone()),
        ev(true, false, Some(other_now), None),
    );
}

#[test]
fn slot_functions_use_the_local_date_of_the_instant() {
    // The slot functions read `at_ms`, not the clock's now (here 0).
    let c = clock(0, new_york());
    // 2026-06-10 02:00 UTC is 06-09 22:00 EDT: the latest 23:00 is 06-08
    // 23:00 EDT (06-09 03:00 UTC), the next is 06-09 23:00 EDT.
    let at = utc(2026, 6, 10, 2, 0);
    assert_eq!(
        last_slot_at_or_before(&daily(23, 0), at, &c),
        Some(utc(2026, 6, 9, 3, 0))
    );
    assert_eq!(
        first_slot_after(&daily(23, 0), at, &c),
        Some(utc(2026, 6, 10, 3, 0))
    );
    // +05:30: 00:00 local on 2026-11-26 is 11-25 18:30 UTC.
    let c = clock(0, fixed_zone(330));
    let at = utc(2026, 11, 25, 19, 0);
    assert_eq!(
        last_slot_at_or_before(&daily(0, 0), at, &c),
        Some(utc(2026, 11, 25, 18, 30))
    );
    assert_eq!(
        first_slot_after(&daily(0, 0), at, &c),
        Some(utc(2026, 11, 26, 18, 30))
    );
}

// ---------------------------------------------------------------------------
// AC 2, 3: every_hours with no failure
// ---------------------------------------------------------------------------

#[test]
fn every_hours_is_due_with_no_success_and_at_n_hours_but_not_one_ms_short() {
    let now = utc(2026, 11, 25, 12, 0);
    for &n in EVERY_HOURS.iter() {
        let span = i64::from(n) * HOUR_MS;
        for zone in [utc_zone(), london()] {
            assert_eq!(
                eval_at(&every(n), None, now, zone.clone()),
                ev(true, false, Some(now), None),
                "every {n} hours, never backed up"
            );
            let at_n = succeeded(now - span, "created");
            assert_eq!(
                eval_at(&every(n), Some(&at_n), now, zone.clone()),
                ev(true, false, Some(now), None),
                "every {n} hours, last success exactly {n} h ago"
            );
            let short = succeeded(now - span + 1, "created");
            assert_eq!(
                eval_at(&every(n), Some(&short), now, zone.clone()),
                ev(false, false, Some(now + 1), None),
                "every {n} hours, last success {n} h - 1 ms ago"
            );
        }
    }
}

#[test]
fn every_hours_is_due_when_the_last_success_is_after_now() {
    // The clock went back: a success after now makes it due at once.
    let now = utc(2026, 11, 25, 12, 0);
    for later in [1, HOUR_MS, 2 * DAY_MS] {
        let s = succeeded(now + later, "created");
        assert_eq!(
            eval_at(&every(6), Some(&s), now, utc_zone()),
            ev(true, false, Some(now), None),
            "last success {later} ms after now"
        );
    }
    // A success exactly at now is not after now.
    let s = succeeded(now, "created");
    assert_eq!(
        eval_at(&every(6), Some(&s), now, utc_zone()),
        ev(false, false, Some(now + 6 * HOUR_MS), None),
    );
}

// ---------------------------------------------------------------------------
// AC 4: every_hours with a failure pending
// ---------------------------------------------------------------------------

#[test]
fn every_hours_failure_retries_one_hour_after_the_last_attempt() {
    assert_eq!(RETRY_AFTER_MS, 3_600_000);
    let attempt = utc(2026, 11, 25, 14, 0);
    let success = utc(2026, 11, 25, 12, 0);
    let s = failed(attempt, Some(success));
    let retry = attempt + 3_600_000;
    let next = success + 6 * HOUR_MS;
    assert_eq!(
        eval_at(&every(6), Some(&s), retry - 1, london()),
        ev(false, true, Some(next), Some(retry)),
        "1 ms before the retry"
    );
    assert_eq!(
        eval_at(&every(6), Some(&s), retry, london()),
        ev(true, true, Some(next), Some(retry)),
        "at the retry"
    );

    // The schedule's next run can be at or before now while the retry waits.
    let old_success = attempt - 7 * HOUR_MS;
    let s = failed(attempt, Some(old_success));
    assert_eq!(
        eval_at(&every(6), Some(&s), attempt + 30 * MIN_MS, utc_zone()),
        ev(false, true, Some(old_success + 6 * HOUR_MS), Some(retry)),
        "a due schedule still waits for the retry"
    );

    // A failure with no success yet: next run now, retry an hour after the attempt.
    let s = failed(attempt, None);
    let now = attempt + 30 * MIN_MS;
    assert_eq!(
        eval_at(&every(24), Some(&s), now, utc_zone()),
        ev(false, true, Some(now), Some(retry)),
        "no success yet"
    );

    // A failure code on an attempt at the same instant as the success is not
    // pending; one 1 ms after the success is.
    let s = state(attempt, Some(attempt), "backup_failed");
    assert_eq!(
        eval_at(&every(6), Some(&s), attempt + HOUR_MS, utc_zone()),
        ev(false, false, Some(attempt + 6 * HOUR_MS), None),
        "attempt == success"
    );
    let s = state(attempt, Some(attempt - 1), "backup_failed");
    assert_eq!(
        eval_at(&every(6), Some(&s), attempt + HOUR_MS, utc_zone()),
        ev(true, true, Some(attempt - 1 + 6 * HOUR_MS), Some(retry)),
        "attempt == success + 1 ms"
    );
}

#[test]
fn every_hours_failure_after_now_retries_at_once() {
    // D24: the clock went back after a failed attempt.
    let now = utc(2026, 11, 25, 12, 0);
    let success = now - 2 * HOUR_MS;
    for later in [1, HOUR_MS, 2 * DAY_MS] {
        let s = failed(now + later, Some(success));
        assert_eq!(
            eval_at(&every(6), Some(&s), now, utc_zone()),
            ev(true, true, Some(success + 6 * HOUR_MS), Some(now)),
            "failed attempt {later} ms after now"
        );
    }
    // An attempt exactly at now is not after now: it waits the hour.
    let s = failed(now, Some(success));
    assert_eq!(
        eval_at(&every(6), Some(&s), now, utc_zone()),
        ev(
            false,
            true,
            Some(success + 6 * HOUR_MS),
            Some(now + HOUR_MS)
        ),
    );
    // No success yet and the clock back.
    let s = failed(now + HOUR_MS, None);
    assert_eq!(
        eval_at(&every(24), Some(&s), now, utc_zone()),
        ev(true, true, Some(now), Some(now)),
    );
}

// ---------------------------------------------------------------------------
// AC 5: daily with a failure pending
// ---------------------------------------------------------------------------

#[test]
fn daily_failure_retries_at_the_earlier_of_the_next_slot_and_one_hour() {
    let sched = daily(3, 0);
    let slot = utc(2026, 11, 25, 3, 0);
    let yesterday = slot - DAY_MS;

    // Failed at 02:30: the 03:00 slot comes before 03:30.
    let s = failed(utc(2026, 11, 25, 2, 30), Some(yesterday));
    assert_eq!(
        eval_at(&sched, Some(&s), utc(2026, 11, 25, 2, 45), utc_zone()),
        ev(false, true, Some(slot), Some(slot)),
        "02:30 failure at 02:45"
    );
    assert_eq!(
        eval_at(&sched, Some(&s), slot - 1, utc_zone()),
        ev(false, true, Some(slot), Some(slot)),
        "02:30 failure 1 ms before the slot"
    );
    assert_eq!(
        eval_at(&sched, Some(&s), slot, utc_zone()),
        ev(true, true, Some(slot), Some(slot)),
        "02:30 failure at the slot"
    );

    // Failed at 03:10: tomorrow's slot is later than 04:10.
    let s = failed(utc(2026, 11, 25, 3, 10), Some(yesterday));
    let retry = utc(2026, 11, 25, 4, 10);
    assert_eq!(
        eval_at(&sched, Some(&s), utc(2026, 11, 25, 3, 20), utc_zone()),
        ev(false, true, Some(slot), Some(retry)),
        "03:10 failure at 03:20"
    );
    assert_eq!(
        eval_at(&sched, Some(&s), retry - 1, utc_zone()),
        ev(false, true, Some(slot), Some(retry)),
        "03:10 failure 1 ms before 04:10"
    );
    assert_eq!(
        eval_at(&sched, Some(&s), retry, utc_zone()),
        ev(true, true, Some(slot), Some(retry)),
        "03:10 failure at 04:10"
    );

    // An attempt exactly at the slot: the next slot is strictly after it.
    let s = failed(slot, Some(yesterday));
    assert_eq!(
        eval_at(&sched, Some(&s), slot + 30 * MIN_MS, utc_zone()),
        ev(false, true, Some(slot), Some(slot + HOUR_MS)),
        "failure at the slot"
    );

    // Both sides of "the earlier of": attempt at 02:00 (equal), at 02:00 + 1 ms
    // (the slot is earlier), at 02:00 - 1 ms (the hour is earlier).
    let now = utc(2026, 11, 25, 2, 10);
    for (attempt, want_retry) in [
        (slot - HOUR_MS, slot),
        (slot - HOUR_MS + 1, slot),
        (slot - HOUR_MS - 1, slot - 1),
    ] {
        let s = failed(attempt, Some(yesterday));
        assert_eq!(
            eval_at(&sched, Some(&s), now, utc_zone()),
            ev(false, true, Some(slot), Some(want_retry)),
            "attempt {attempt}"
        );
    }

    // In London summer time, daily 03:00 is 02:00 UTC.
    let bst_slot = utc(2026, 6, 10, 2, 0);
    let s = failed(utc(2026, 6, 10, 1, 30), Some(bst_slot - DAY_MS));
    assert_eq!(
        eval_at(&sched, Some(&s), utc(2026, 6, 10, 1, 45), london()),
        ev(false, true, Some(bst_slot), Some(bst_slot)),
        "BST 02:30 failure"
    );
    let s = failed(utc(2026, 6, 10, 2, 10), Some(bst_slot - DAY_MS));
    assert_eq!(
        eval_at(&sched, Some(&s), utc(2026, 6, 10, 2, 20), london()),
        ev(false, true, Some(bst_slot), Some(utc(2026, 6, 10, 3, 10))),
        "BST 03:10 failure"
    );
}

#[test]
fn daily_and_weekly_failure_after_now_retries_at_once() {
    // D24: a failed attempt after now (the clock went back) retries at now.
    let now = utc(2026, 11, 25, 10, 0);
    let slot = utc(2026, 11, 25, 3, 0);
    for later in [1, HOUR_MS, 2 * DAY_MS] {
        let s = failed(now + later, Some(slot - DAY_MS));
        assert_eq!(
            eval_at(&daily(3, 0), Some(&s), now, utc_zone()),
            ev(true, true, Some(slot), Some(now)),
            "daily, failed attempt {later} ms after now"
        );
    }
    let s = failed(now, Some(slot - DAY_MS));
    assert_eq!(
        eval_at(&daily(3, 0), Some(&s), now, utc_zone()),
        ev(false, true, Some(slot), Some(now + HOUR_MS)),
        "daily, failed attempt exactly at now"
    );

    // Weekly monday 03:00; 2026-11-25 is a Wednesday.
    let monday = utc(2026, 11, 23, 3, 0);
    let s = failed(now + 2 * DAY_MS, Some(monday - 7 * DAY_MS));
    assert_eq!(
        eval_at(&weekly(Weekday::Mon, 3, 0), Some(&s), now, utc_zone()),
        ev(true, true, Some(monday), Some(now)),
        "weekly, failed attempt after now"
    );
}

// ---------------------------------------------------------------------------
// AC 6: off
// ---------------------------------------------------------------------------

#[test]
fn off_is_never_due_and_has_no_next_run_or_retry() {
    let now = utc(2026, 11, 25, 12, 0);
    let cases: [(&str, Option<DestinationState>, bool); 6] = [
        (
            "a failure an hour ago",
            Some(failed(now - HOUR_MS, Some(now - 2 * DAY_MS))),
            true,
        ),
        (
            "a failure with no success",
            Some(failed(now - 3 * HOUR_MS, None)),
            true,
        ),
        (
            "a failure after now",
            Some(failed(now + HOUR_MS, Some(now - DAY_MS))),
            true,
        ),
        (
            "a failure long ago",
            Some(failed(now - 30 * DAY_MS, None)),
            true,
        ),
        ("never backed up", None, false),
        (
            "backed up a week ago",
            Some(succeeded(now - 7 * DAY_MS, "created")),
            false,
        ),
    ];
    for (what, s, pending) in cases {
        for zone in [utc_zone(), london()] {
            assert_eq!(
                eval_at(&Schedule::Off, s.as_ref(), now, zone),
                ev(false, pending, None, None),
                "off, {what}"
            );
        }
    }

    // The slot functions have no slot for off or every_hours.
    let c = clock(now, utc_zone());
    assert_eq!(last_slot_at_or_before(&Schedule::Off, now, &c), None);
    assert_eq!(first_slot_after(&Schedule::Off, now, &c), None);
    for &n in EVERY_HOURS.iter() {
        assert_eq!(
            last_slot_at_or_before(&every(n), now, &c),
            None,
            "every {n}"
        );
        assert_eq!(first_slot_after(&every(n), now, &c), None, "every {n}");
    }
}

// ---------------------------------------------------------------------------
// AC 7: missed daily slots, and D24 clock-back for daily / weekly
// ---------------------------------------------------------------------------

#[test]
fn daily_missed_slots_are_due_once_then_not_until_the_next_slot() {
    let sched = daily(3, 0);
    let now = utc(2026, 11, 25, 10, 0);
    let slot = utc(2026, 11, 25, 3, 0);
    let tomorrow = slot + DAY_MS;

    // Never backed up: due since the latest slot (R33).
    assert_eq!(
        eval_at(&sched, None, now, utc_zone()),
        ev(true, false, Some(slot), None),
    );

    // Last success 11-22 03:00: the 23rd, 24th and 25th were missed. Due once,
    // since the latest slot.
    let s = succeeded(slot - 3 * DAY_MS, "created");
    assert_eq!(
        eval_at(&sched, Some(&s), now, utc_zone()),
        ev(true, false, Some(slot), None),
        "three missed slots"
    );

    // The catch-up run at now: not due until tomorrow's slot.
    let s = succeeded(now, "created");
    assert_eq!(
        eval_at(&sched, Some(&s), now, utc_zone()),
        ev(false, false, Some(tomorrow), None),
        "after the catch-up run"
    );
    assert_eq!(
        eval_at(&sched, Some(&s), tomorrow - 1, utc_zone()),
        ev(false, false, Some(tomorrow), None),
        "1 ms before tomorrow's slot"
    );
    assert_eq!(
        eval_at(&sched, Some(&s), tomorrow, utc_zone()),
        ev(true, false, Some(tomorrow), None),
        "at tomorrow's slot"
    );

    // A success exactly at the slot counts; 1 ms before it does not.
    let s = succeeded(slot, "created");
    assert_eq!(
        eval_at(&sched, Some(&s), slot, utc_zone()),
        ev(false, false, Some(tomorrow), None),
        "success at the slot, now at the slot"
    );
    let s = succeeded(slot - 1, "created");
    assert_eq!(
        eval_at(&sched, Some(&s), slot + HOUR_MS, utc_zone()),
        ev(true, false, Some(slot), None),
        "success 1 ms before the slot"
    );
    // 1 ms before the slot, the latest slot is yesterday's.
    assert_eq!(
        eval_at(&sched, Some(&s), slot - 1, utc_zone()),
        ev(false, false, Some(slot), None),
        "now 1 ms before the slot"
    );
}

#[test]
fn daily_success_after_now_is_not_due_and_next_is_the_first_slot_after_it() {
    // D24: the clock went back past the last success.
    let sched = daily(3, 0);
    let now = utc(2026, 11, 25, 10, 0);
    let tomorrow = utc(2026, 11, 26, 3, 0);
    for (success, want_next) in [
        (utc(2026, 11, 25, 12, 0), tomorrow),
        (tomorrow - 1, tomorrow),
        (tomorrow, tomorrow + DAY_MS),
        (tomorrow + HOUR_MS, tomorrow + DAY_MS),
    ] {
        let s = succeeded(success, "created");
        assert_eq!(
            eval_at(&sched, Some(&s), now, utc_zone()),
            ev(false, false, Some(want_next), None),
            "success at {success}"
        );
    }

    // Weekly monday 03:00: a success on the coming Monday's slot (the clock
    // went back five days) runs next on the Monday after.
    let s = succeeded(utc(2026, 11, 30, 3, 0), "created");
    assert_eq!(
        eval_at(&weekly(Weekday::Mon, 3, 0), Some(&s), now, utc_zone()),
        ev(false, false, Some(utc(2026, 12, 7, 3, 0)), None),
    );
}

// ---------------------------------------------------------------------------
// AC 8: DST gap and overlap
// ---------------------------------------------------------------------------

#[test]
fn dst_gap_slot_resolves_to_the_first_valid_minute_after() {
    // New York, 2026-03-08: 02:00 EST jumps to 03:00 EDT at 07:00 UTC.
    let c = clock(0, new_york());
    let jump = utc(2026, 3, 8, 7, 0);
    let before = utc(2026, 3, 7, 7, 30); // 03-07 02:30 EST
    let after = utc(2026, 3, 9, 6, 30); // 03-09 02:30 EDT
    let sched = daily(2, 30);
    assert_eq!(last_slot_at_or_before(&sched, jump, &c), Some(jump));
    assert_eq!(last_slot_at_or_before(&sched, jump - 1, &c), Some(before));
    assert_eq!(first_slot_after(&sched, before, &c), Some(jump));
    assert_eq!(first_slot_after(&sched, jump, &c), Some(after));

    // Each skipped minute lands on 03:00 EDT; the minute before the gap and
    // 03:00 itself are their own instants.
    for (h, m, want) in [
        (1, 59, utc(2026, 3, 8, 6, 59)),
        (2, 0, jump),
        (2, 1, jump),
        (2, 59, jump),
        (3, 0, jump),
        (3, 1, utc(2026, 3, 8, 7, 1)),
    ] {
        assert_eq!(
            first_slot_after(&daily(h, m), utc(2026, 3, 8, 0, 0), &c),
            Some(want),
            "new york daily {h:02}:{m:02} on 03-08"
        );
    }

    // London, 2026-03-29: 01:00 GMT jumps to 02:00 BST at 01:00 UTC.
    let c = clock(0, london());
    let jump = utc(2026, 3, 29, 1, 0);
    assert_eq!(
        last_slot_at_or_before(&daily(1, 30), jump, &c),
        Some(jump),
        "london daily 01:30 on 03-29"
    );
    assert_eq!(
        last_slot_at_or_before(&daily(1, 30), jump - 1, &c),
        Some(utc(2026, 3, 28, 1, 30)),
    );

    // evaluate: not due 1 ms before the shifted slot, due at it.
    let sched = daily(2, 30);
    let s = succeeded(before, "created");
    let jump = utc(2026, 3, 8, 7, 0);
    assert_eq!(
        eval_at(&sched, Some(&s), jump - 1, new_york()),
        ev(false, false, Some(jump), None),
    );
    assert_eq!(
        eval_at(&sched, Some(&s), jump, new_york()),
        ev(true, false, Some(jump), None),
    );
}

#[test]
fn dst_overlap_slot_is_the_first_occurrence_and_not_due_again_at_the_second() {
    // New York, 2026-11-01: 02:00 EDT goes back to 01:00 EST at 06:00 UTC, so
    // 01:30 happens at 05:30 UTC (EDT) and 06:30 UTC (EST).
    let c = clock(0, new_york());
    let first = utc(2026, 11, 1, 5, 30);
    let second = utc(2026, 11, 1, 6, 30);
    let next_day = utc(2026, 11, 2, 6, 30); // 11-02 01:30 EST
    let sched = daily(1, 30);
    assert_eq!(last_slot_at_or_before(&sched, second, &c), Some(first));
    assert_eq!(last_slot_at_or_before(&sched, first, &c), Some(first));
    assert_eq!(
        last_slot_at_or_before(&sched, first - 1, &c),
        Some(utc(2026, 10, 31, 5, 30))
    );
    assert_eq!(first_slot_after(&sched, first, &c), Some(next_day));

    // evaluate: due at the first occurrence, not again at the second.
    let s = succeeded(utc(2026, 10, 31, 5, 30), "created");
    assert_eq!(
        eval_at(&sched, Some(&s), first, new_york()),
        ev(true, false, Some(first), None),
        "at the first 01:30"
    );
    let s = succeeded(first, "created");
    assert_eq!(
        eval_at(&sched, Some(&s), second, new_york()),
        ev(false, false, Some(next_day), None),
        "at the second 01:30"
    );

    // Backward jump on the same day: a success at 06:40 UTC with now at
    // 05:40 UTC is at or after the latest slot (05:30 UTC); not due.
    let s = succeeded(utc(2026, 11, 1, 6, 40), "created");
    assert_eq!(
        eval_at(&sched, Some(&s), utc(2026, 11, 1, 5, 40), new_york()),
        ev(false, false, Some(next_day), None),
        "clock went back an hour"
    );

    // London, 2026-10-25: 02:00 BST goes back to 01:00 GMT at 01:00 UTC.
    let c = clock(0, london());
    let first = utc(2026, 10, 25, 0, 30);
    assert_eq!(
        last_slot_at_or_before(&daily(1, 30), utc(2026, 10, 25, 1, 30), &c),
        Some(first),
        "london 01:30 twice"
    );
    assert_eq!(
        last_slot_at_or_before(&daily(1, 0), utc(2026, 10, 25, 1, 0), &c),
        Some(utc(2026, 10, 25, 0, 0)),
        "london 01:00 twice"
    );
    // 02:00 happens once, in GMT: the offset at 01:00 UTC is already GMT.
    assert_eq!(
        last_slot_at_or_before(&daily(2, 0), utc(2026, 10, 25, 2, 0), &c),
        Some(utc(2026, 10, 25, 2, 0)),
    );
    assert_eq!(
        last_slot_at_or_before(&daily(2, 0), utc(2026, 10, 25, 2, 0) - 1, &c),
        Some(utc(2026, 10, 24, 1, 0)),
    );
}

// ---------------------------------------------------------------------------
// AC 9: weekly
// ---------------------------------------------------------------------------

#[test]
fn weekly_resolves_to_the_latest_matching_day_and_first_slot_after_to_the_next() {
    let sched = weekly(Weekday::Mon, 9, 0);
    let c = clock(0, utc_zone());
    // 2026-11-25 is a Wednesday.
    let now = utc(2026, 11, 25, 12, 0);
    let monday = utc(2026, 11, 23, 9, 0);
    let next_monday = utc(2026, 11, 30, 9, 0);
    let last_monday = utc(2026, 11, 16, 9, 0);
    assert_eq!(last_slot_at_or_before(&sched, now, &c), Some(monday));
    assert_eq!(first_slot_after(&sched, now, &c), Some(next_monday));
    assert_eq!(last_slot_at_or_before(&sched, monday, &c), Some(monday));
    assert_eq!(first_slot_after(&sched, monday, &c), Some(next_monday));
    assert_eq!(
        last_slot_at_or_before(&sched, monday - 1, &c),
        Some(last_monday)
    );
    assert_eq!(first_slot_after(&sched, monday - 1, &c), Some(monday));
    // Sunday 23:59 still resolves to the Monday before.
    assert_eq!(
        last_slot_at_or_before(&sched, utc(2026, 11, 29, 23, 59), &c),
        Some(monday)
    );

    // evaluate
    let s = succeeded(last_monday, "created");
    assert_eq!(
        eval_at(&sched, Some(&s), now, utc_zone()),
        ev(true, false, Some(monday), None),
        "last success the Monday before"
    );
    let s = succeeded(monday + 5 * MIN_MS, "created");
    assert_eq!(
        eval_at(&sched, Some(&s), now, utc_zone()),
        ev(false, false, Some(next_monday), None),
        "backed up Monday"
    );

    // London summer time: 2026-06-08 is a Monday; 09:00 BST is 08:00 UTC.
    let c = clock(0, london());
    let at = utc(2026, 6, 10, 12, 0);
    assert_eq!(
        last_slot_at_or_before(&sched, at, &c),
        Some(utc(2026, 6, 8, 8, 0))
    );
    assert_eq!(
        first_slot_after(&sched, at, &c),
        Some(utc(2026, 6, 15, 8, 0))
    );

    // Across the March change: Sunday 12:00 is 12:00 UTC on 03-22 and
    // 11:00 UTC on 03-29.
    let sunday = weekly(Weekday::Sun, 12, 0);
    assert_eq!(
        first_slot_after(&sunday, utc(2026, 3, 22, 12, 0), &c),
        Some(utc(2026, 3, 29, 11, 0))
    );
    assert_eq!(
        last_slot_at_or_before(&sunday, utc(2026, 3, 30, 0, 0), &c),
        Some(utc(2026, 3, 29, 11, 0))
    );
}

#[test]
fn weekly_slot_lands_on_each_named_day() {
    // 2026-11-28 12:00 UTC is a Saturday.
    let c = clock(0, utc_zone());
    let at = utc(2026, 11, 28, 12, 0);
    for (day, last, first) in [
        (Weekday::Mon, (11, 23), (11, 30)),
        (Weekday::Tue, (11, 24), (12, 1)),
        (Weekday::Wed, (11, 25), (12, 2)),
        (Weekday::Thu, (11, 26), (12, 3)),
        (Weekday::Fri, (11, 27), (12, 4)),
        (Weekday::Sat, (11, 28), (12, 5)),
        (Weekday::Sun, (11, 22), (11, 29)),
    ] {
        let sched = weekly(day, 9, 0);
        assert_eq!(
            last_slot_at_or_before(&sched, at, &c),
            Some(utc(2026, last.0, last.1, 9, 0)),
            "{day:?} last"
        );
        assert_eq!(
            first_slot_after(&sched, at, &c),
            Some(utc(2026, first.0, first.1, 9, 0)),
            "{day:?} first"
        );
    }
}

// ---------------------------------------------------------------------------
// AC 10: unchanged
// ---------------------------------------------------------------------------

#[test]
fn unchanged_is_not_a_failure_and_counts_as_the_slot_success() {
    let now = utc(2026, 11, 25, 10, 0);
    let slot = utc(2026, 11, 25, 3, 0);

    let s = succeeded(slot + 5 * MIN_MS, "unchanged");
    assert_eq!(
        eval_at(&daily(3, 0), Some(&s), now, utc_zone()),
        ev(false, false, Some(slot + DAY_MS), None),
        "daily"
    );

    let monday = utc(2026, 11, 23, 3, 0);
    let s = succeeded(monday + 5 * MIN_MS, "unchanged");
    assert_eq!(
        eval_at(&weekly(Weekday::Mon, 3, 0), Some(&s), now, utc_zone()),
        ev(false, false, Some(monday + 7 * DAY_MS), None),
        "weekly"
    );

    let s = succeeded(now - HOUR_MS, "unchanged");
    assert_eq!(
        eval_at(&every(6), Some(&s), now, utc_zone()),
        ev(false, false, Some(now + 5 * HOUR_MS), None),
        "every_hours"
    );

    // The result decides: an unchanged or created attempt after the last
    // success is not a failure, a failure code there is.
    let attempt = now - 30 * MIN_MS;
    let success = now - 2 * HOUR_MS;
    for result in ["unchanged", "created"] {
        let s = state(attempt, Some(success), result);
        assert_eq!(
            eval_at(&every(6), Some(&s), now, utc_zone()),
            ev(false, false, Some(success + 6 * HOUR_MS), None),
            "{result} attempt after the success"
        );
    }
    let s = state(attempt, Some(success), "backup_failed");
    assert_eq!(
        eval_at(&every(6), Some(&s), now, utc_zone()),
        ev(
            false,
            true,
            Some(success + 6 * HOUR_MS),
            Some(attempt + HOUR_MS)
        ),
        "backup_failed attempt after the success"
    );
}

// ---------------------------------------------------------------------------
// D30: a failed attempt before the last success (the clock went back)
// ---------------------------------------------------------------------------

#[test]
fn failed_attempt_before_the_last_success_is_still_pending() {
    // The success is after now (the clock went back), and the attempt
    // failed: the attempt is before the success, not after it.
    let now = utc(2026, 11, 25, 10, 0);
    let success = now + 2 * HOUR_MS;

    // every_hours: pending, waits an hour from the attempt; not hammered.
    let attempt = now - 30 * MIN_MS;
    let s = failed(attempt, Some(success));
    assert_eq!(
        eval_at(&every(6), Some(&s), now, utc_zone()),
        ev(false, true, Some(now), Some(attempt + HOUR_MS)),
        "every_hours, attempt 30 minutes before now"
    );
    // At the retry the schedule is due (success still after the clock).
    let at_retry = attempt + HOUR_MS;
    assert_eq!(
        eval_at(&every(6), Some(&s), at_retry, utc_zone()),
        ev(true, true, Some(at_retry), Some(at_retry)),
        "every_hours, at the retry"
    );
    assert_eq!(
        eval_at(&every(6), Some(&s), at_retry - 1, utc_zone()),
        ev(false, true, Some(at_retry - 1), Some(at_retry)),
        "every_hours, 1 ms before the retry"
    );
    // An attempt exactly at now, success 1 ms later, is still pending.
    let s = failed(now, Some(now + 1));
    assert_eq!(
        eval_at(&every(6), Some(&s), now, utc_zone()),
        ev(false, true, Some(now), Some(now + HOUR_MS)),
        "every_hours, success 1 ms after the attempt"
    );

    // daily 03:00: the success Thursday 01:00 is after Wednesday's slot.
    let next_slot = utc(2026, 11, 26, 3, 0);
    let attempt = utc(2026, 11, 25, 9, 20);
    let thursday_success = utc(2026, 11, 26, 1, 0);
    let s = failed(attempt, Some(thursday_success));
    assert_eq!(
        eval_at(&daily(3, 0), Some(&s), now, utc_zone()),
        ev(false, true, Some(next_slot), Some(attempt + HOUR_MS)),
        "daily, retry in 20 minutes"
    );
    assert_eq!(
        eval_at(&daily(3, 0), Some(&s), attempt + HOUR_MS, utc_zone()),
        ev(true, true, Some(next_slot), Some(attempt + HOUR_MS)),
        "daily, at the retry"
    );

    // weekly monday 03:00: the next slot after the success is Monday.
    let monday = utc(2026, 11, 30, 3, 0);
    assert_eq!(
        eval_at(&weekly(Weekday::Mon, 3, 0), Some(&s), now, utc_zone()),
        ev(false, true, Some(monday), Some(attempt + HOUR_MS)),
        "weekly, retry in 20 minutes"
    );
    assert_eq!(
        eval_at(
            &weekly(Weekday::Mon, 3, 0),
            Some(&s),
            attempt + HOUR_MS,
            utc_zone()
        ),
        ev(true, true, Some(monday), Some(attempt + HOUR_MS)),
        "weekly, at the retry"
    );

    // off: the failure is reported, nothing retries.
    assert_eq!(
        eval_at(&Schedule::Off, Some(&s), now, utc_zone()),
        ev(false, true, None, None),
        "off"
    );
}

#[test]
fn only_a_failure_at_the_success_instant_is_not_pending() {
    let now = utc(2026, 11, 25, 10, 0);
    let at = now - 30 * MIN_MS;
    // A failure code on the very instant of the success is the success's
    // own attempt: not pending, no retry.
    let s = state(at, Some(at), "backup_failed");
    assert_eq!(
        eval_at(&every(6), Some(&s), now, utc_zone()),
        ev(false, false, Some(at + 6 * HOUR_MS), None),
        "attempt == success"
    );
    // One millisecond either side is pending.
    for (attempt, success) in [(at - 1, at), (at + 1, at)] {
        let s = state(attempt, Some(success), "backup_failed");
        assert_eq!(
            eval_at(&every(6), Some(&s), now, utc_zone()),
            ev(
                false,
                true,
                Some(success + 6 * HOUR_MS),
                Some(attempt + HOUR_MS)
            ),
            "attempt {attempt} vs success {success}"
        );
    }
    // A success result is never a failure, whatever the order.
    for result in ["created", "unchanged"] {
        let s = state(at - HOUR_MS, Some(at), result);
        assert_eq!(
            eval_at(&every(6), Some(&s), now, utc_zone()),
            ev(false, false, Some(at + 6 * HOUR_MS), None),
            "{result} attempt before the success"
        );
    }
}
