//! Request contract v2: the JSON requests that the Swift bridge takes and the records it returns, and the
//! validator that every layer agrees with. [`ActivityKit`](crate::ActivityKit) builds these for you; use them to
//! check or send requests that come as JSON. `contracts/request.schema.json` and `tests/fixtures/layout-requests.json`
//! hold the same rules; `docs/request-contract.md` describes them.

mod build;
mod path;
mod validation;
mod weight;

#[cfg(test)]
mod fullscreen_tests;
#[cfg(test)]
mod limit_tests;
#[cfg(test)]
mod model_tests;
#[cfg(test)]
mod presentation_tests;
#[cfg(test)]
mod replace_tests;
#[cfg(test)]
mod rule_tests;
#[cfg(test)]
mod small_tests;
#[cfg(test)]
mod stale_tests;
#[cfg(test)]
mod surface_tests;
#[cfg(test)]
mod toggle_tests;

pub use crate::layout::{Island, IslandExpanded};
pub use validation::{Validate, validate_request};
pub(crate) use validation::{valid_file_name, valid_handle, valid_time};
pub use weight::weight;

pub(crate) use validation::require;

use crate::{
    Values,
    layout::{Bindable, Color, Node, Style},
};
use serde::{Deserialize, Deserializer, Serialize};
use std::collections::BTreeMap;

/// The contract's version, which every request and record carries.
pub(crate) const SCHEMA_VERSION: u8 = 2;

/// Reads a member that may be absent but never `null`.
pub(crate) fn non_null<'de, D: Deserializer<'de>, T: Deserialize<'de>>(
    deserializer: D,
) -> Result<Option<T>, D::Error> {
    T::deserialize(deserializer).map(Some)
}

pub(crate) fn none<T>(member: &Option<T>) -> bool {
    member.is_none()
}

/// The values a layout shows and the revision they carry. An update replaces the whole map.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
#[non_exhaustive]
pub struct LayoutSnapshot {
    pub revision: u64,
    pub values: Values,
    /// When the system may show the activity as out of date, in epoch milliseconds.
    #[serde(default, deserialize_with = "non_null", skip_serializing_if = "none")]
    pub stale_at: Option<u64>,
    /// When the content was made, in epoch milliseconds. ActivityKit (iOS 17.2) drops content older than what it
    /// shows, and a retry after `STALE_REVISION` compares it.
    #[serde(default, deserialize_with = "non_null", skip_serializing_if = "none")]
    pub timestamp: Option<u64>,
}

/// The wire member `layout`: one tree per region, the two tints and the URL a tap opens. The layout is set when
/// the activity starts, and an update can replace it; only a bound `background`, `keyline` or `url` follows the values.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
#[non_exhaustive]
pub struct LayoutRegions {
    pub lock_screen: Node,
    #[serde(default, deserialize_with = "non_null", skip_serializing_if = "none")]
    pub island: Option<Island>,
    /// Tint behind the lock screen presentation.
    #[serde(default, deserialize_with = "non_null", skip_serializing_if = "none")]
    pub background: Option<Bindable<Color>>,
    /// Tint of the Dynamic Island keyline.
    #[serde(default, deserialize_with = "non_null", skip_serializing_if = "none")]
    pub keyline: Option<Bindable<Color>>,
    /// The URL a tap on the activity opens the app with: a URL, or bound to a text value that is one.
    #[serde(default, deserialize_with = "non_null", skip_serializing_if = "none")]
    pub url: Option<Bindable<String>>,
    /// The tree for the small activity family, on Apple Watch and in CarPlay.
    #[serde(default, deserialize_with = "non_null", skip_serializing_if = "none")]
    pub small: Option<Node>,
}

/// Lock screen visibility of the Android notification. iOS checks it and then ignores it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
#[non_exhaustive]
pub enum AndroidVisibility {
    Public,
    Private,
    Secret,
}

/// Options of the contract that only an Android backend reads; iOS checks and ignores them.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
#[non_exhaustive]
pub struct AndroidOptions {
    pub visibility: AndroidVisibility,
}

/// What an Android backend does when it cannot promote the notification. iOS ignores it; this crate sends `none`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
#[non_exhaustive]
pub enum Fallback {
    None,
    Notification,
}

/// The request `start_layout`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
#[non_exhaustive]
pub struct LayoutStartInput {
    /// The app's key: an active activity with the same key and the same request is the same activity.
    pub activity_key: String,
    pub schema_version: u8,
    pub fallback: Fallback,
    pub layout: LayoutRegions,
    /// Styles by token; nodes name them with `style`.
    #[serde(default, deserialize_with = "non_null", skip_serializing_if = "none")]
    pub styles: Option<BTreeMap<String, Style>>,
    pub snapshot: LayoutSnapshot,
    #[serde(default, deserialize_with = "non_null", skip_serializing_if = "none")]
    pub android: Option<AndroidOptions>,
    /// What the activity asks ActivityKit for: `"token"`, or `{"channel": "<id>"}` (iOS 18).
    #[serde(default, deserialize_with = "non_null", skip_serializing_if = "none")]
    pub push: Option<PushWire>,
}

/// What a start asks for: a push token of the activity's own, or a broadcast channel.
#[derive(Debug, Clone, PartialEq, Eq)]
#[non_exhaustive]
pub enum PushWire {
    Token,
    Channel(String),
}

impl Serialize for PushWire {
    fn serialize<S: serde::Serializer>(
        &self,
        serializer: S,
    ) -> std::result::Result<S::Ok, S::Error> {
        use serde::ser::SerializeMap;
        match self {
            Self::Token => serializer.serialize_str("token"),
            Self::Channel(id) => {
                let mut map = serializer.serialize_map(Some(1))?;
                map.serialize_entry("channel", id)?;
                map.end()
            }
        }
    }
}

impl<'de> Deserialize<'de> for PushWire {
    fn deserialize<D: serde::Deserializer<'de>>(
        deserializer: D,
    ) -> std::result::Result<Self, D::Error> {
        #[derive(Deserialize)]
        #[serde(deny_unknown_fields)]
        struct ChannelWire {
            channel: String,
        }
        #[derive(Deserialize)]
        #[serde(untagged)]
        enum Wire {
            Name(String),
            Channel(ChannelWire),
        }
        match Wire::deserialize(deserializer)? {
            Wire::Name(name) if name == "token" => Ok(Self::Token),
            Wire::Name(name) => Err(serde::de::Error::custom(format!("unknown push {name:?}"))),
            Wire::Channel(ChannelWire { channel }) => Ok(Self::Channel(channel)),
        }
    }
}

/// The request `update_layout`: every value again, with a higher revision. With `layout` it replaces the layout of
/// the activity, with the styles of `styles`; the values then follow the new layout, and later updates and an end
/// with content keep it.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
#[non_exhaustive]
pub struct LayoutUpdateInput {
    pub id: String,
    pub snapshot: LayoutSnapshot,
    #[serde(default, deserialize_with = "non_null", skip_serializing_if = "none")]
    pub layout: Option<LayoutRegions>,
    /// The styles of `layout`, by token; only with a layout.
    #[serde(default, deserialize_with = "non_null", skip_serializing_if = "none")]
    pub styles: Option<BTreeMap<String, Style>>,
}

/// When the system removes an ended activity.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "camelCase", deny_unknown_fields)]
#[non_exhaustive]
pub enum EndPolicy {
    #[non_exhaustive]
    Immediate {},
    #[non_exhaustive]
    Default {},
    /// At this time in epoch milliseconds, or four hours after the end, whichever comes first.
    #[non_exhaustive]
    After { at: u64 },
}

/// The request `end_layout`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
#[non_exhaustive]
pub struct EndInput {
    pub id: String,
    pub policy: EndPolicy,
    /// The final content, checked like an update. Without it the activity ends showing its last accepted content.
    #[serde(default, deserialize_with = "non_null", skip_serializing_if = "none")]
    pub snapshot: Option<LayoutSnapshot>,
}

/// The lifecycle of an activity as ActivityKit reports it. More states may come, so a match needs a `_` arm:
///
/// ```compile_fail,E0004
/// // AK-STATE-1: without a `_` arm the match does not compile.
/// use activitykit::State;
/// fn on_screen(state: State) -> bool {
///     match state {
///         State::Pending | State::Ended | State::Dismissed | State::Unknown => false,
///         State::Active | State::Stale => true,
///     }
/// }
/// ```
///
/// ```
/// // AK-STATE-1: with one it does.
/// use activitykit::State;
/// fn on_screen(state: State) -> bool {
///     match state {
///         State::Pending | State::Ended | State::Dismissed | State::Unknown => false,
///         State::Active | State::Stale => true,
///         _ => false,
///     }
/// }
/// ```
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
#[non_exhaustive]
pub enum State {
    /// Scheduled and not started yet (iOS 26).
    Pending,
    Active,
    /// Past its stale date (iOS 16.2 and later).
    Stale,
    /// Ended; the system may still show it.
    Ended,
    /// Gone from the screen.
    Dismissed,
    /// Not reported yet, or a state that this version does not know.
    #[serde(other)]
    Unknown,
}

/// A layout activity as the Swift layer reports it. It does not repeat the layout.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
#[non_exhaustive]
pub struct LayoutActivityRecord {
    pub id: String,
    pub activity_key: String,
    pub schema_version: u8,
    pub snapshot: LayoutSnapshot,
    pub state: State,
    /// What the widget leaves out, such as `layout.custom.<name>` for a custom view the app does not register.
    pub degraded_features: Vec<String>,
    /// The content's relevance score, when the Swift layer knows it.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub relevance: Option<f64>,
}
