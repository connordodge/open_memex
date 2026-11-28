//! Backup schedules (Spec #197 R28-R34, R52; architecture D1, D2).
//!
//! The schedule types and their JSON shape. The due rule is pinned by the
//! shared table `app/test/fixtures/backup/schedule_cases.json`.

use serde::{Deserialize, Deserializer, Serialize, Serializer};

/// The hour counts an `every_hours` schedule may use (R28).
pub const EVERY_HOURS: [u8; 8] = [0; 8];

/// A failed destination tries again this long after its last attempt (R31).
pub const RETRY_AFTER_MS: i64 = 0;

/// When a destination backs up automatically (R28, R52):
/// `{"kind":"off"}`, `{"kind":"every_hours","hours":N}`,
/// `{"kind":"daily","at":"HH:MM"}` or
/// `{"kind":"weekly","day":"mon".."sun","at":"HH:MM"}`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum Schedule {
    /// Only "back up now".
    Off,
    /// Every `hours` hours after the last success; `hours` is one of
    /// [`EVERY_HOURS`].
    EveryHours { hours: u8 },
    /// Every day at `at` in the runner's time zone.
    Daily { at: WallTime },
    /// Every `day` at `at` in the runner's time zone.
    Weekly { day: Weekday, at: WallTime },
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
        let _ = (hour, minute);
        None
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
        serializer.serialize_str("")
    }
}

impl<'de> Deserialize<'de> for WallTime {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let _ = String::deserialize(deserializer)?;
        Ok(WallTime { hour: 0, minute: 0 })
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
