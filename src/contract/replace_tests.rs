//! An update that replaces the layout: the members `layout` and `styles` of `update_layout`.

use super::{LayoutSnapshot, LayoutStartInput, LayoutUpdateInput, Validate, validate_request};
use crate::{Error, values};
use serde_json::json;

fn replace() -> serde_json::Value {
    json!({
        "id": "la-1",
        "snapshot": {"revision": 4, "values": {"eta": "5 min"}},
        "layout": {"lockScreen": {"type": "text", "bind": "eta", "style": "big"}},
        "styles": {"big": {"size": 40.0}}
    })
}

fn start() -> LayoutStartInput {
    serde_json::from_value(json!({
        "activityKey": "job:1", "schemaVersion": 2, "fallback": "none",
        "layout": {"lockScreen": {"type": "text", "bind": "status"}},
        "snapshot": {"revision": 0, "values": {"status": "Packing"}}
    }))
    .unwrap()
}

// AK-REPLACE-3
#[test]
fn an_update_carries_a_layout_beside_its_snapshot() {
    let input: LayoutUpdateInput = serde_json::from_value(replace()).unwrap();
    assert!(input.layout.is_some() && input.styles.is_some());
    assert_eq!(serde_json::to_value(&input).unwrap(), replace());
    let plain = LayoutUpdateInput::new("la-1", LayoutSnapshot::new(1, values! { "eta" => "1" }));
    assert_eq!(
        serde_json::to_value(&plain).unwrap(),
        json!({"id":"la-1","snapshot":{"revision":1,"values":{"eta":"1"}}}),
        "an update without a layout is written as before"
    );
    let built = LayoutUpdateInput::new("la-1", input.snapshot.clone())
        .layout(input.layout.clone().unwrap())
        .styles(input.styles.clone().unwrap());
    assert_eq!(built, input, "the builders make the same request");
    assert_eq!(validate_request("update_layout", replace()), Ok(()));
}

// AK-REPLACE-3
#[test]
fn a_replace_is_checked_as_a_start() {
    let mut unbound = replace();
    unbound["layout"]["lockScreen"]["bind"] = json!("missing");
    assert!(matches!(
        validate_request("update_layout", unbound),
        Err(Error::InvalidInput(_))
    ));
    let mut unknown_style = replace();
    unknown_style["layout"]["lockScreen"]["style"] = json!("nothing");
    assert!(matches!(
        validate_request("update_layout", unknown_style),
        Err(Error::InvalidInput(_))
    ));
    let mut styles_alone = replace();
    styles_alone.as_object_mut().unwrap().remove("layout");
    assert!(
        matches!(
            validate_request("update_layout", styles_alone),
            Err(Error::InvalidInput(_))
        ),
        "styles belong to a layout"
    );
    let mut heavy = replace();
    for key in ["a", "b", "c", "d"] {
        heavy["snapshot"]["values"][key] = json!("x".repeat(1000));
    }
    assert!(matches!(
        validate_request("update_layout", heavy),
        Err(Error::PayloadTooLarge(_))
    ));
}

// AK-REPLACE-5
#[test]
fn a_start_takes_a_replace_with_other_keys_and_checks_later_updates_against_it() {
    let start = start();
    let replace: LayoutUpdateInput = serde_json::from_value(replace()).unwrap();
    assert_eq!(
        start.validate_update(&replace),
        Ok(()),
        "a replace may change the keys"
    );
    let plain =
        LayoutUpdateInput::new("la-1", LayoutSnapshot::new(5, values! { "eta" => "4 min" }));
    assert!(
        start.validate_update(&plain).is_err(),
        "against the start, the replace's keys are unknown"
    );
    let replaced = start.replaced_by(&replace);
    assert_eq!(replaced.layout, replace.layout.clone().unwrap());
    assert_eq!(replaced.styles, replace.styles);
    assert_eq!(replaced.snapshot, replace.snapshot);
    assert_eq!(replaced.activity_key, start.activity_key);
    assert_eq!(
        replaced.validate_update(&plain),
        Ok(()),
        "later updates follow the replace"
    );
    let old = LayoutUpdateInput::new("la-1", LayoutSnapshot::new(6, values! { "status" => "x" }));
    assert!(replaced.validate_update(&old).is_err());
    let kept = start.replaced_by(&plain);
    assert!(
        kept.layout == start.layout
            && kept.styles == start.styles
            && kept.snapshot == plain.snapshot,
        "an update without a layout keeps the layout"
    );
    assert!(replace.validate().is_ok());
    let end = super::EndInput::new("la-1", super::EndPolicy::immediate())
        .snapshot(LayoutSnapshot::new(6, values! { "eta" => "done" }));
    assert_eq!(
        replaced.validate_end(&end),
        Ok(()),
        "the end follows the replace too"
    );
    assert!(start.validate_end(&end).is_err());
}
