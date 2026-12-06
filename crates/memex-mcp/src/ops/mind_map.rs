//! A mind map's view state: the value of its `mind_map` frontmatter key
//! (Spec #349 TD3, TD4; rulings D4, D7).
//!
//! The app is its only writer (`memex update --mind-map-json`,
//! `PATCH /notes/{note_id}` `mind_map`); agents have no path to it. The
//! value is checked strictly here: the app's own reader is lenient, so a
//! value this module refuses never reaches a vault.
//!
//! ```json
//! {"layout": "balanced",
//!  "collapsed": [[], ["Getting there"], ["Eat & drink", "Pastéis de nata"]],
//!  "sides": {"Where to stay": "left"}}
//! ```

use serde_json::Value;

use crate::cli::{CodedError, InvalidArgument, Role};

/// The frontmatter key that holds a mind map's view state.
pub const KEY: &str = "mind_map";

/// The `layout` values.
const LAYOUTS: [&str; 2] = ["balanced", "right"];

/// The values of a `sides` entry.
const SIDES: [&str; 2] = ["left", "right"];

/// A refused value: code `invalid_argument`, message `invalid mind_map: …`.
fn invalid(why: impl std::fmt::Display) -> InvalidArgument {
    InvalidArgument(format!("invalid mind_map: {why}"))
}

/// Parses `--mind-map-json` text and checks it with [`validate`]. Text that
/// is not JSON is `invalid_argument` too.
pub fn parse(text: &str) -> Result<Value, InvalidArgument> {
    let value: Value =
        serde_json::from_str(text).map_err(|e| invalid(format!("not JSON ({e})")))?;
    validate(&value)?;
    Ok(value)
}

/// Checks a view state against TD3: a JSON object whose keys are a subset
/// of `layout`, `collapsed` and `sides`; `layout` is `"balanced"` or
/// `"right"`; `collapsed` is an array of arrays of strings (`[]` is the
/// central node); `sides` is an object whose values are `"left"` or
/// `"right"`. `{}` (every default) is valid.
pub fn validate(value: &Value) -> Result<(), InvalidArgument> {
    let Some(object) = value.as_object() else {
        return Err(invalid(format!("{value} is not an object")));
    };
    for (key, field) in object {
        match key.as_str() {
            "layout" => validate_layout(field)?,
            "collapsed" => validate_collapsed(field)?,
            "sides" => validate_sides(field)?,
            other => {
                return Err(invalid(format!(
                    "unknown key {other:?} (layout, collapsed or sides)"
                )))
            }
        }
    }
    Ok(())
}

fn validate_layout(field: &Value) -> Result<(), InvalidArgument> {
    match field.as_str() {
        Some(layout) if LAYOUTS.contains(&layout) => Ok(()),
        _ => Err(invalid(format!(
            "layout {field} is not \"balanced\" or \"right\""
        ))),
    }
}

fn validate_collapsed(field: &Value) -> Result<(), InvalidArgument> {
    let Some(paths) = field.as_array() else {
        return Err(invalid(format!("collapsed {field} is not an array")));
    };
    for path in paths {
        let is_path = path
            .as_array()
            .is_some_and(|titles| titles.iter().all(Value::is_string));
        if !is_path {
            return Err(invalid(format!(
                "collapsed entry {path} is not an array of strings"
            )));
        }
    }
    Ok(())
}

fn validate_sides(field: &Value) -> Result<(), InvalidArgument> {
    let Some(sides) = field.as_object() else {
        return Err(invalid(format!("sides {field} is not an object")));
    };
    for (title, side) in sides {
        let ok = side.as_str().is_some_and(|s| SIDES.contains(&s));
        if !ok {
            return Err(invalid(format!(
                "side {side} of {title:?} is not \"left\" or \"right\""
            )));
        }
    }
    Ok(())
}

/// The frontmatter to store: `stored` with its `mind_map` key set to
/// `view` (replaced whole) and every other key as stored. Refused with
/// `role_rule` unless `stored` is a mind map's (`role: mind-map`).
pub fn merge(note_id: &str, stored: &Value, view: Value) -> Result<Value, CodedError> {
    let is_map = stored.get("role").and_then(Value::as_str) == Some(Role::MindMap.as_str());
    match stored.as_object() {
        Some(object) if is_map => {
            let mut merged = object.clone();
            merged.insert(KEY.to_string(), view);
            Ok(Value::Object(merged))
        }
        _ => Err(CodedError::new(
            "role_rule",
            format!("note {note_id} is not a mind map (role: mind-map)"),
        )),
    }
}

