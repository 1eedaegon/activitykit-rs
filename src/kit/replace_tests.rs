//! An update that replaces the layout of a running activity.

use super::tests::{kit, started};
use super::*;
use crate::{
    Bound, Style, Value,
    layout::{text, vstack},
    values,
};
use futures_lite::future::block_on;

fn replacement() -> Layout {
    Layout::new(vstack([
        text("Replaced").style("big"),
        text(Bound::key("eta")),
    ]))
    .style("big", Style::new().size(40.0))
}

// AK-REPLACE-3
#[test]
fn an_update_with_a_layout_sends_it_beside_the_values() {
    let (kit, fake) = kit();
    let activity = started(&kit);
    block_on(activity.update_with(Update::new(values! { "eta" => "5 min" }).layout(replacement())))
        .unwrap();
    let sent = fake.sent(Call::Update);
    let request = &sent[0]["request"];
    assert_eq!(request["layout"]["lockScreen"]["type"], "vstack");
    assert_eq!(request["styles"]["big"]["size"], 40.0);
    assert_eq!(
        request["snapshot"]["values"],
        serde_json::json!({"eta": "5 min"})
    );
    assert_eq!(activity.values()["eta"], Value::from("5 min"));
    assert_eq!(activity.revision(), Some(1));
    // Later updates send their values alone: the Swift layer keeps the replaced layout in every later content.
    block_on(activity.update(values! { "eta" => "4 min" })).unwrap();
    let later = &fake.sent(Call::Update)[1]["request"];
    assert!(later.get("layout").is_none() && later.get("styles").is_none());
}

// AK-REPLACE-3, AK-UPDATE-9
#[test]
fn a_replace_that_breaks_the_contract_is_refused_before_it_is_sent() {
    let (kit, fake) = kit();
    let activity = started(&kit);
    let unbound = Layout::new(text(Bound::key("missing")));
    let refused =
        block_on(activity.update_with(Update::new(values! { "eta" => "1" }).layout(unbound)));
    assert!(matches!(refused, Err(Error::InvalidInput(_))));
    assert!(fake.sent(Call::Update).is_empty());
    block_on(activity.update_with(Update::new(values! { "eta" => "1" }).layout(replacement())))
        .unwrap();
    assert_eq!(
        activity.revision(),
        Some(1),
        "the refused replace reserved no revision"
    );
}
