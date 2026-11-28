//! WI #199 (W0a, Spec #197 R28-R34, R52; architecture D1, D4): the shared
//! schedule table `app/test/fixtures/backup/schedule_cases.json`, the Rust
//! schedule types and their JSON shape, and the backup module registration.
//! The Dart half is `app/test/state/backup_schedule_types_test.dart`.

use std::collections::BTreeMap;
use std::fs;
use std::path::PathBuf;

use memex_core::backup::schedule::{Schedule, WallTime, Weekday, EVERY_HOURS, RETRY_AFTER_MS};
use memex_core::backup::state::DestinationState;
use serde_json::{json, Value};

const HOUR_MS: i64 = 3_600_000;
const DAY_MS: i64 = 86_400_000;
const R52_EVERY_HOURS: [u8; 8] = [1, 2, 3, 4, 6, 8, 12, 24];
const DAYS: [(Weekday, &str); 7] = [
    (Weekday::Mon, "mon"),
    (Weekday::Tue, "tue"),
    (Weekday::Wed, "wed"),
    (Weekday::Thu, "thu"),
    (Weekday::Fri, "fri"),
    (Weekday::Sat, "sat"),
    (Weekday::Sun, "sun"),
];

fn crate_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
}

fn table() -> Value {
    let path = crate_dir().join("../../app/test/fixtures/backup/schedule_cases.json");
    let raw = fs::read_to_string(&path).unwrap_or_else(|e| panic!("read {}: {e}", path.display()));
    serde_json::from_str(&raw).unwrap_or_else(|e| panic!("schedule_cases.json: {e}"))
}

fn cases(t: &Value) -> &Vec<Value> {
    let rows = t["cases"].as_array().expect("cases is an array");
    assert!(!rows.is_empty(), "cases is not empty");
    rows
}

fn name(row: &Value) -> &str {
    row["name"].as_str().expect("every row has a name")
}

fn kind(row: &Value) -> &str {
    row["schedule"]["kind"].as_str().expect("schedule.kind")
}

fn opt_i64(v: &Value, what: &str) -> Option<i64> {
    if v.is_null() {
        None
    } else {
        Some(
            v.as_i64()
                .unwrap_or_else(|| panic!("{what}: unix ms or null")),
        )
    }
}

fn now(row: &Value) -> i64 {
    row["now"].as_i64().expect("now is unix ms")
}

fn success(row: &Value) -> Option<i64> {
    opt_i64(&row["state"]["last_success_at"], name(row))
}

fn attempt(row: &Value) -> Option<i64> {
    opt_i64(&row["state"]["last_attempt_at"], name(row))
}

fn result(row: &Value) -> Option<&str> {
    row["state"]["last_result"].as_str()
}

fn expected_bool(row: &Value, key: &str) -> bool {
    row["expected"][key]
        .as_bool()
        .unwrap_or_else(|| panic!("{}: expected.{key} is a bool", name(row)))
}

fn expected_ms(row: &Value, key: &str) -> Option<i64> {
    let v = &row["expected"][key];
    opt_i64(v, &format!("{}: expected.{key}", name(row)))
}

/// The zone's transitions as (from_ms, offset minutes).
fn zone(t: &Value, zone: &str) -> Vec<(i64, i64)> {
    t["zones"][zone]["transitions"]
        .as_array()
        .unwrap_or_else(|| panic!("zone {zone} has a transitions list"))
        .iter()
        .map(|tr| {
            (
                tr["from_ms"].as_i64().expect("from_ms is unix ms"),
                tr["offset_minutes"]
                    .as_i64()
                    .expect("offset_minutes is an integer"),
            )
        })
        .collect()
}

fn offset_at(transitions: &[(i64, i64)], at: i64) -> i64 {
    transitions
        .iter()
        .rfind(|(from, _)| *from <= at)
        .map(|(_, o)| *o)
        .unwrap_or_else(|| panic!("no transition at or before {at}"))
}

fn is_failure_pending(row: &Value) -> bool {
    if row["state"].is_null() {
        return false;
    }
    let r = result(row).expect("state.last_result is a string");
    let failed = r != "created" && r != "unchanged";
    let att = attempt(row).expect("state.last_attempt_at is unix ms");
    // D30: a failed attempt before the last success (the clock went back) is
    // still pending; only one at the success instant is not.
    failed && success(row).is_none_or(|s| att != s)
}

// ---------------------------------------------------------------------------
// AC 1: the table covers every case, and every row's outputs follow the rule
// ---------------------------------------------------------------------------

#[test]
fn schedule_cases_json_covers_every_ac1_case() {
    let t = table();
    let rows = cases(&t);
    assert_eq!(EVERY_HOURS, R52_EVERY_HOURS, "EVERY_HOURS is R28's list");

    for row in rows {
        let exp = row["expected"]
            .as_object()
            .unwrap_or_else(|| panic!("{}: expected", name(row)));
        let mut keys: Vec<&str> = exp.keys().map(String::as_str).collect();
        keys.sort_unstable();
        assert_eq!(
            keys,
            ["due", "failure_pending", "next_run_at", "retry_at"],
            "{}: exactly the four outputs",
            name(row)
        );
        expected_bool(row, "due");
        expected_bool(row, "failure_pending");
        expected_ms(row, "next_run_at");
        expected_ms(row, "retry_at");
        // A row's state is a backup-state.json destination entry.
        if !row["state"].is_null() {
            let s: DestinationState = serde_json::from_value(row["state"].clone())
                .unwrap_or_else(|e| panic!("{}: state is a DestinationState: {e}", name(row)));
            assert_eq!(
                serde_json::to_value(&s).unwrap(),
                row["state"],
                "{}",
                name(row)
            );
        }
    }

    let any = |what: &str, f: &dyn Fn(&Value) -> bool| {
        assert!(
            rows.iter().any(f),
            "schedule_cases.json has no row for: {what}"
        );
    };

    // each kind, and every_hours for every N in EVERY_HOURS
    for k in ["off", "daily", "weekly"] {
        any(&format!("kind {k}"), &|r| kind(r) == k);
    }
    for n in EVERY_HOURS {
        any(&format!("every_hours {n}"), &|r| {
            kind(r) == "every_hours" && r["schedule"]["hours"].as_u64() == Some(u64::from(n))
        });
    }
    // no success yet, under each kind
    for k in ["off", "every_hours", "daily", "weekly"] {
        any(&format!("{k} with no success yet"), &|r| {
            kind(r) == k && (r["state"].is_null() || success(r).is_none())
        });
    }
    // clock went back: the last success is after now
    any("the clock went back (last success after now)", &|r| {
        success(r).is_some_and(|s| s > now(r))
    });
    // a failure pending under each kind
    for k in ["off", "every_hours", "daily", "weekly"] {
        any(&format!("a failure pending under {k}"), &|r| {
            kind(r) == k && is_failure_pending(r) && expected_bool(r, "failure_pending")
        });
    }
    // catch-up: several missed slots make it due exactly once; the row after
    // the one catch-up run is not due
    for (k, period) in [
        ("every_hours", None),
        ("daily", Some(DAY_MS)),
        ("weekly", Some(7 * DAY_MS)),
    ] {
        any(&format!("{k} catch-up after several missed slots"), &|r| {
            let p = period.unwrap_or_else(|| {
                i64::from(r["schedule"]["hours"].as_u64().unwrap_or(0) as u8) * HOUR_MS
            });
            kind(r) == k
                && !is_failure_pending(r)
                && success(r).is_some_and(|s| p > 0 && now(r) - s >= 2 * p)
                && expected_bool(r, "due")
        });
    }
    // DST gap: a skipped wall time runs at the first valid minute after it,
    // the transition instant of a spring-forward change
    any(
        "a DST gap (skipped time runs at the first valid minute after)",
        &|r| {
            let k = kind(r);
            if k != "daily" && k != "weekly" {
                return false;
            }
            let trs = zone(&t, r["zone"].as_str().unwrap());
            let next = expected_ms(r, "next_run_at");
            trs.windows(2)
                .any(|w| w[1].1 > w[0].1 && next == Some(w[1].0) && expected_bool(r, "due"))
        },
    );
    // DST overlap: a repeated wall time on the day of a fall-back change
    any("a DST overlap (repeated time runs once)", &|r| {
        let k = kind(r);
        if k != "daily" && k != "weekly" {
            return false;
        }
        let trs = zone(&t, r["zone"].as_str().unwrap());
        trs.windows(2)
            .any(|w| w[1].1 < w[0].1 && (now(r) - w[1].0).abs() < DAY_MS)
    });
    // clock went back after a failed attempt (last attempt after now): retry at
    // once, under every kind that retries
    for k in ["every_hours", "daily", "weekly"] {
        any(
            &format!("{k} with a failed attempt after now retrying at once"),
            &|r| {
                kind(r) == k
                    && expected_bool(r, "failure_pending")
                    && attempt(r).is_some_and(|a| a > now(r))
                    && expected_ms(r, "retry_at") == Some(now(r))
                    && expected_bool(r, "due")
            },
        );
    }
    // the attempt boundary: a failed attempt exactly now waits the full hour
    any("a failed attempt exactly now (not after it)", &|r| {
        kind(r) == "every_hours"
            && expected_bool(r, "failure_pending")
            && attempt(r) == Some(now(r))
            && expected_ms(r, "retry_at") == Some(now(r) + HOUR_MS)
            && !expected_bool(r, "due")
    });
    // D30: a failed attempt now, after the clock went back past the last
    // success, is pending and waits the hour (no retry on every tick)
    for k in ["every_hours", "daily"] {
        any(
            &format!("{k} failed attempt now before the last success (D30)"),
            &|r| {
                kind(r) == k
                    && expected_bool(r, "failure_pending")
                    && attempt(r) == Some(now(r))
                    && success(r).is_some_and(|s| s > now(r))
                    && expected_ms(r, "retry_at") == Some(now(r) + HOUR_MS)
                    && !expected_bool(r, "due")
            },
        );
    }
    // clock went back past a slot: the next run is a slot after the success
    for k in ["daily", "weekly"] {
        any(
            &format!("{k} clock back with the next run after the last success"),
            &|r| {
                kind(r) == k
                    && !is_failure_pending(r)
                    && success(r).is_some_and(|s| s > now(r))
                    && expected_ms(r, "next_run_at").is_some_and(|n| n > success(r).unwrap())
            },
        );
    }
    // slot-exact: a failed attempt exactly at the slot retries an hour later
    // (the slot itself is not "the first slot after" the attempt)
    for k in ["daily", "weekly"] {
        any(&format!("{k} failed attempt exactly at a slot"), &|r| {
            kind(r) == k
                && expected_bool(r, "failure_pending")
                && attempt(r).is_some_and(|a| {
                    a <= now(r)
                        && expected_ms(r, "next_run_at") == Some(a)
                        && expected_ms(r, "retry_at") == Some(a + HOUR_MS)
                        && !expected_bool(r, "due")
                })
        });
        // a success exactly at the slot with now at the slot: the next run is
        // the slot after, not the same instant
        any(
            &format!("{k} success at a slot with now at the slot"),
            &|r| {
                kind(r) == k
                    && !is_failure_pending(r)
                    && success(r) == Some(now(r))
                    && expected_ms(r, "next_run_at").is_some_and(|n| n > now(r))
                    && !expected_bool(r, "due")
            },
        );
    }
    // weekly rows whose slot's local date is not its UTC date, so a weekday
    // taken from the UTC date picks the wrong day, in both directions
    for (what, want_ahead) in [("ahead of", true), ("behind", false)] {
        any(
            &format!("a weekly slot whose local date is {what} UTC's"),
            &|r| {
                if kind(r) != "weekly" {
                    return false;
                }
                let Some(slot) = expected_ms(r, "next_run_at") else {
                    return false;
                };
                let off = offset_at(&zone(&t, r["zone"].as_str().unwrap()), slot) * 60_000;
                let local_day = (slot + off).div_euclid(DAY_MS);
                let utc_day = slot.div_euclid(DAY_MS);
                if want_ahead {
                    local_day > utc_day
                } else {
                    local_day < utc_day
                }
            },
        );
    }
    // unchanged counts as a success
    any("unchanged counting as a success", &|r| {
        result(r) == Some("unchanged")
            && !expected_bool(r, "failure_pending")
            && !expected_bool(r, "due")
    });
}

#[test]
fn schedule_cases_rows_obey_the_due_rule_invariants() {
    let t = table();
    assert_eq!(
        t["retry_after_ms"].as_i64(),
        Some(RETRY_AFTER_MS),
        "header retry_after_ms"
    );
    assert_eq!(RETRY_AFTER_MS, HOUR_MS, "retries are hourly (R31)");
    let header_hours: Vec<u8> = t["every_hours"]
        .as_array()
        .expect("header every_hours")
        .iter()
        .map(|v| v.as_u64().expect("an hour count") as u8)
        .collect();
    assert_eq!(header_hours, EVERY_HOURS.to_vec(), "header every_hours");

    for row in cases(&t) {
        let n = name(row);
        let now = now(row);
        let due = expected_bool(row, "due");
        let pending = expected_bool(row, "failure_pending");
        let next = expected_ms(row, "next_run_at");
        let retry = expected_ms(row, "retry_at");
        assert_eq!(
            pending,
            is_failure_pending(row),
            "{n}: failure_pending (D2)"
        );

        if kind(row) == "off" {
            assert!(!due, "{n}: off is never due");
            assert_eq!(
                (next, retry),
                (None, None),
                "{n}: off has no next run or retry"
            );
            continue;
        }
        let next = next.unwrap_or_else(|| panic!("{n}: next_run_at is set for {}", kind(row)));
        if pending {
            let retry = retry.unwrap_or_else(|| panic!("{n}: a pending failure has retry_at"));
            let att = attempt(row).unwrap();
            assert_eq!(due, now >= retry, "{n}: due at retry_at");
            if att > now {
                assert_eq!(
                    retry, now,
                    "{n}: a last attempt after now (the clock went back) retries at once"
                );
            } else if kind(row) == "every_hours" {
                assert_eq!(
                    retry,
                    att + RETRY_AFTER_MS,
                    "{n}: every_hours retries after an hour"
                );
            } else {
                assert!(
                    retry > att && retry <= att + RETRY_AFTER_MS,
                    "{n}: daily/weekly retry is the earlier of an hour and the next slot"
                );
            }
        } else {
            assert_eq!(retry, None, "{n}: no retry without a pending failure");
            assert_eq!(
                due,
                next <= now,
                "{n}: due exactly when next_run_at has come"
            );
        }
        if kind(row) != "every_hours" {
            if let Some(s) = success(row).filter(|s| *s > now) {
                assert!(
                    next > s,
                    "{n}: after a clock-back the next run is a slot after the last success"
                );
            }
        }
        if kind(row) == "every_hours" {
            let hours = i64::from(row["schedule"]["hours"].as_u64().unwrap() as u8);
            let want = match success(row) {
                Some(s) if s <= now => s + hours * HOUR_MS,
                _ => now,
            };
            assert_eq!(
                next, want,
                "{n}: every_hours next run counts from the last success"
            );
        }
    }
}

// ---------------------------------------------------------------------------
// AC 2: zones are explicit offset transitions
// ---------------------------------------------------------------------------

#[test]
fn schedule_cases_zones_are_explicit_offset_transitions() {
    let t = table();
    let zones = t["zones"].as_object().expect("zones is an object");
    assert!(!zones.is_empty(), "the table defines its zones");
    let mut with_dst = 0;
    for (z, def) in zones {
        let trs = zone(&t, z);
        assert!(!trs.is_empty(), "{z}: at least one transition");
        assert!(def["transitions"].as_array().unwrap().iter().all(|tr| {
            let o = tr.as_object().unwrap();
            o.len() == 2 && o.contains_key("from_ms") && o.contains_key("offset_minutes")
        }));
        assert!(
            trs.windows(2).all(|w| w[0].0 < w[1].0),
            "{z}: transitions sorted by from_ms"
        );
        assert!(
            trs.iter().all(|(_, o)| (-720..=840).contains(o)),
            "{z}: real offsets"
        );
        let offsets: std::collections::BTreeSet<i64> = trs.iter().map(|(_, o)| *o).collect();
        if offsets.len() > 1 {
            with_dst += 1;
        }
    }
    assert!(with_dst >= 2, "at least two zones change offset (DST)");

    let mut used: BTreeMap<&str, usize> = BTreeMap::new();
    for row in cases(&t) {
        let n = name(row);
        let z = row["zone"]
            .as_str()
            .unwrap_or_else(|| panic!("{n}: names its zone"));
        assert!(
            zones.contains_key(z),
            "{n}: zone {z} is defined in the table"
        );
        *used.entry(z).or_default() += 1;
        let first = zone(&t, z)[0].0;
        let instants = [
            Some(now(row)),
            attempt(row),
            success(row),
            expected_ms(row, "next_run_at"),
            expected_ms(row, "retry_at"),
        ];
        for at in instants.into_iter().flatten() {
            assert!(at >= first, "{n}: {at} is inside zone {z}'s transitions");
            offset_at(&zone(&t, z), at);
        }
    }
    assert_eq!(
        used.len(),
        zones.len(),
        "every defined zone is used: {used:?}"
    );
}

// ---------------------------------------------------------------------------
// AC 3: Schedule JSON is exactly R52's four shapes
// ---------------------------------------------------------------------------

#[test]
fn schedule_round_trips_every_schedule_in_the_table() {
    let t = table();
    for row in cases(&t) {
        let n = name(row);
        let json = &row["schedule"];
        let s: Schedule = serde_json::from_value(json.clone())
            .unwrap_or_else(|e| panic!("{n}: {json} parses: {e}"));
        let back = serde_json::to_value(s).unwrap();
        assert_eq!(&back, json, "{n}: round-trips exactly");
        let again: Schedule = serde_json::from_value(back).unwrap();
        assert_eq!(again, s, "{n}: parses back to the same schedule");
        match (kind(row), s) {
            ("off", Schedule::Off) => {}
            ("every_hours", Schedule::EveryHours { hours }) => {
                assert_eq!(json["hours"].as_u64(), Some(u64::from(hours)), "{n}");
            }
            ("daily", Schedule::Daily { at }) => {
                let want = json["at"].as_str().unwrap();
                assert_eq!(format!("{:02}:{:02}", at.hour(), at.minute()), want, "{n}");
            }
            ("weekly", Schedule::Weekly { day, at }) => {
                let want = json["at"].as_str().unwrap();
                assert_eq!(format!("{:02}:{:02}", at.hour(), at.minute()), want, "{n}");
                let (_, wire) = DAYS.iter().find(|(d, _)| *d == day).unwrap();
                assert_eq!(json["day"].as_str(), Some(*wire), "{n}");
            }
            (k, s) => panic!("{n}: kind {k} parsed as {s:?}"),
        }
    }
}

#[test]
fn schedule_serializes_exactly_the_four_r52_shapes() {
    // Built from run-time values, so the constructors run.
    let hours: u8 = "6".parse().unwrap();
    let (h, m): (u8, u8) = ("03".parse().unwrap(), "00".parse().unwrap());
    let at = WallTime::new(h, m).expect("03:00 is a wall time");
    assert_eq!((at.hour(), at.minute()), (3, 0));

    assert_eq!(
        serde_json::to_value(Schedule::Off).unwrap(),
        json!({"kind": "off"})
    );
    assert_eq!(
        serde_json::to_value(Schedule::EveryHours { hours }).unwrap(),
        json!({"kind": "every_hours", "hours": 6})
    );
    assert_eq!(
        serde_json::to_value(Schedule::Daily { at }).unwrap(),
        json!({"kind": "daily", "at": "03:00"})
    );
    for (i, (day, wire)) in DAYS.iter().enumerate() {
        let at = WallTime::new(23 - i as u8, 59 - i as u8).expect("a wall time");
        let want =
            json!({"kind": "weekly", "day": wire, "at": format!("{:02}:{:02}", 23 - i, 59 - i)});
        assert_eq!(
            serde_json::to_value(Schedule::Weekly { day: *day, at }).unwrap(),
            want
        );
        let parsed: Schedule = serde_json::from_value(want.clone()).unwrap();
        assert_eq!(parsed, Schedule::Weekly { day: *day, at }, "{want}");
    }
}

#[test]
fn wall_time_accepts_00_00_to_23_59_and_rejects_the_rest() {
    for h in 0..24u8 {
        for m in 0..60u8 {
            let w = WallTime::new(h, m).unwrap_or_else(|| panic!("{h}:{m} is a wall time"));
            assert_eq!((w.hour(), w.minute()), (h, m));
            let text = format!("{h:02}:{m:02}");
            let s: Schedule = serde_json::from_value(json!({"kind": "daily", "at": text}))
                .unwrap_or_else(|e| panic!("{text}: {e}"));
            assert_eq!(s, Schedule::Daily { at: w }, "{text}");
            assert_eq!(serde_json::to_value(s).unwrap()["at"], json!(text));
        }
    }
    for (h, m) in [(24, 0), (12, 60), (25, 0), (0, 60), (255, 255)] {
        assert_eq!(WallTime::new(h, m), None, "{h}:{m} is not a wall time");
    }
}

// ---------------------------------------------------------------------------
// AC 4: deserialization rejects what R52 does not allow
// ---------------------------------------------------------------------------

#[test]
fn schedule_rejects_every_hours_outside_every_hours() {
    for n in 0..=255u8 {
        let parsed = serde_json::from_value::<Schedule>(json!({"kind": "every_hours", "hours": n}));
        if R52_EVERY_HOURS.contains(&n) {
            assert_eq!(
                parsed.ok(),
                Some(Schedule::EveryHours { hours: n }),
                "every_hours {n}"
            );
        } else {
            assert!(
                parsed.is_err(),
                "every_hours {n} is rejected, got {parsed:?}"
            );
        }
    }
    for bad in [
        json!(-1),
        json!(256),
        json!(1000),
        json!(6.5),
        json!("6"),
        Value::Null,
    ] {
        let parsed =
            serde_json::from_value::<Schedule>(json!({"kind": "every_hours", "hours": bad}));
        assert!(parsed.is_err(), "every_hours {bad} is rejected");
    }
}

#[test]
fn schedule_rejects_an_at_that_is_not_hh_mm() {
    for at in [
        "24:00", "7:5", "12:60", "7:05", "07:5", "+1:00", "03:00:00", "0300", "", "12.30", "12-30",
        "12 30", "03:00\n",
    ] {
        let daily = serde_json::from_value::<Schedule>(json!({"kind": "daily", "at": at}));
        assert!(daily.is_err(), "daily at {at:?} is rejected, got {daily:?}");
        let weekly =
            serde_json::from_value::<Schedule>(json!({"kind": "weekly", "day": "mon", "at": at}));
        assert!(
            weekly.is_err(),
            "weekly at {at:?} is rejected, got {weekly:?}"
        );
    }
}

#[test]
fn schedule_rejects_every_invalid_schedule_in_the_table() {
    let t = table();
    let invalid = t["invalid_schedules"]
        .as_array()
        .expect("invalid_schedules is an array");
    assert!(invalid.len() >= 30, "the table lists the invalid schedules");
    for row in invalid {
        let n = name(row);
        let parsed = serde_json::from_value::<Schedule>(row["json"].clone());
        assert!(
            parsed.is_err(),
            "{n}: {} is rejected, got {parsed:?}",
            row["json"]
        );
    }
    // The unknown day and kind cases are in the list.
    let names: Vec<&str> = invalid.iter().map(name).collect();
    for want in [
        "weekly day monday",
        "kind hourly",
        "every_hours 5",
        "daily at 24:00",
        "off with hours",
        "daily with a day",
        "weekly with hours",
    ] {
        assert!(names.contains(&want), "invalid_schedules has {want:?}");
    }
}

#[test]
fn schedule_rejects_a_key_the_shape_does_not_list() {
    let shapes = [
        json!({"kind": "off"}),
        json!({"kind": "every_hours", "hours": 6}),
        json!({"kind": "daily", "at": "03:00"}),
        json!({"kind": "weekly", "day": "mon", "at": "03:00"}),
    ];
    for shape in shapes {
        serde_json::from_value::<Schedule>(shape.clone())
            .unwrap_or_else(|e| panic!("{shape} parses: {e}"));
        for (key, value) in [
            ("hours", json!(6)),
            ("at", json!("03:00")),
            ("day", json!("mon")),
            ("tz", json!("UTC")),
            ("kind2", json!(null)),
        ] {
            if shape.get(key).is_some() {
                continue;
            }
            let mut with_extra = shape.clone();
            with_extra[key] = value;
            let parsed = serde_json::from_value::<Schedule>(with_extra.clone());
            assert!(
                parsed.is_err(),
                "{with_extra} is rejected (an extra key), got {parsed:?}"
            );
        }
    }
}

#[test]
fn schedule_constants_match_the_spec() {
    assert_eq!(EVERY_HOURS, [1, 2, 3, 4, 6, 8, 12, 24]);
    assert_eq!(RETRY_AFTER_MS, 3_600_000);
}

// ---------------------------------------------------------------------------
// AC 7: backup/mod.rs registers the new modules; the skeleton files exist
// ---------------------------------------------------------------------------

#[test]
fn backup_mod_declares_schedule_settings_export_and_receive() {
    let dir = crate_dir().join("src/backup");
    let src = fs::read_to_string(dir.join("mod.rs")).expect("read backup/mod.rs");
    let mods: Vec<&str> = src
        .lines()
        .filter_map(|l| l.strip_prefix("pub mod ")?.strip_suffix(';'))
        .collect();
    assert_eq!(
        mods,
        [
            "export",
            "fingerprint",
            "lock",
            "names",
            "receive",
            "restore",
            "run",
            "schedule",
            "settings",
            "snapshot",
            "state"
        ],
        "backup/mod.rs declares the new modules in its sorted pub mod block"
    );
    // Each skeleton file opens with a `//!` module doc. #203 (R2) and #204 (R3)
    // fill the rest, so only the stable part (the leading doc) is pinned here.
    for skeleton in ["settings.rs", "export.rs", "receive.rs"] {
        let path = dir.join(skeleton);
        let text =
            fs::read_to_string(&path).unwrap_or_else(|e| panic!("read {}: {e}", path.display()));
        let first = text.lines().find(|l| !l.trim().is_empty());
        assert!(
            first.is_some_and(|l| l.starts_with("//!")),
            "{skeleton} opens with a //! module doc, got {first:?}"
        );
    }
}
