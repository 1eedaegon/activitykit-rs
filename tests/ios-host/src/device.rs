//! Scenarios for a real iPhone (run.sh's DEVICE), which the simulator cannot run: a push that APNs delivers, and
//! StandBy. No UI test drives them: the app is launched with `-scenario`, and a person, or `examples/apns-sender`,
//! does the rest. docs/testing.md has the steps.

use super::{
    IN_BACKGROUND, Outcome, Reporter, check, cleared, layout, next_event, prepared, state_of,
};
use activitykit::layout::{Color, text, vstack};
use activitykit::{
    ActivityKit, Alert, Bound, End, Event, Layout, Push, Start, State, Style, Value, values,
};
use futures_lite::future::block_on;
use std::sync::atomic::Ordering;
use std::thread;
use std::time::{Duration, Instant, SystemTime};

/// How long `apns` waits for the pushes of the sender.
const PUSHES_FOR: Duration = Duration::from_secs(900);
/// How long after the start of `tour` its scheduled activity begins: time to lock the phone and end the app.
const SCHEDULED_AFTER: Duration = Duration::from_secs(120);
/// The status of the activity `tour` schedules, which `tour-check` finds it began with.
const SCHEDULED_STATUS: &str = "Began on time";
/// How long `tour-settings` watches Settings.
const SETTINGS_FOR: Duration = Duration::from_secs(300);

/// With the Push Notifications capability (run.sh's PUSH=1): starts an activity that asks for a push token, writes
/// the token to `Documents/apns-token.txt` for `examples/apns-sender`, and reports each content that a push brings,
/// until a push ends the activity or 15 minutes pass.
pub(crate) fn apns(reporter: &Reporter) -> Outcome {
    let kit = prepared(reporter)?;
    let events = kit.events();
    let start = Start::new(
        layout(),
        values! { "status" => "Waiting for a push", "tone" => "green", "level" => 0.1 },
    )
    .key("host:apns")
    .push(Push::Token);
    let activity = block_on(kit.start_with(start)).map_err(|error| format!("start: {error}"))?;
    reporter.say(format!("started {}", activity.id()));
    let token = next_event(&events, Duration::from_secs(60), |event| match event {
        Event::PushToken { token, .. } => Some(token),
        _ => None,
    })
    .ok_or("ActivityKit gave no push token within 60 s")?;
    keep("apns-token.txt", &token.to_string())?;
    reporter.say(format!("token {token}"));
    let deadline = Instant::now() + PUSHES_FOR;
    while Instant::now() < deadline {
        let Some(event) = next_event(&events, Duration::from_secs(5), Some) else {
            continue;
        };
        match event {
            Event::Updated { activity, .. } => reporter.say(format!(
                "pushed revision {:?}, status {:?}",
                activity.revision(),
                activity.values().get("status")
            )),
            Event::State { state, .. } if matches!(state, State::Ended | State::Dismissed) => {
                reporter.say(format!("a push ended the activity: {state:?}"));
                return Ok(());
            }
            _ => {}
        }
    }
    Err("no push ended the activity within 15 minutes".into())
}

// AK-REPLACE-6
/// `apns` for a replace by push: a start whose layout is about 3 KB, so that a pushed content of 3 to 4 KB (escaped
/// characters make its bytes exceed its weight) tells whether ActivityKit counts the attributes beside it asks for a token and writes it to `Documents/apns-token.txt`; then
/// `examples/apns-sender replace`, `update` and `end-replaced` push to it, and each content that a push brings is
/// reported with its revision and the length of its status, until a push ends the activity.
pub(crate) fn apns_replace(reporter: &Reporter) -> Outcome {
    let kit = prepared(reporter)?;
    let events = kit.events();
    // A stack holds at most 12 children: the filler is two stacks of 200-letter lines.
    let filler = |lines: usize| vstack((0..lines).map(|_| text("s".repeat(200)).style("filler")));
    let layout = Layout::new(vstack([
        text("Start layout"),
        text(Bound::key("status")),
        filler(7),
        filler(6),
    ]))
    .style("filler", Style::new().size(6.0).line_limit(1));
    let start = Start::new(layout, values! { "status" => "Waiting for a push" })
        .key("host:apns-replace")
        .push(Push::Token);
    let activity = block_on(kit.start_with(start)).map_err(|error| format!("start: {error}"))?;
    reporter.say(format!("started {}", activity.id()));
    let token = next_event(&events, Duration::from_secs(60), |event| match event {
        Event::PushToken { token, .. } => Some(token),
        _ => None,
    })
    .ok_or("ActivityKit gave no push token within 60 s")?;
    keep("apns-token.txt", &token.to_string())?;
    reporter.say(format!("token {token}"));
    let deadline = Instant::now() + PUSHES_FOR;
    while Instant::now() < deadline {
        let Some(event) = next_event(&events, Duration::from_secs(5), Some) else {
            continue;
        };
        match event {
            Event::Updated { activity, .. } => {
                let status = match activity.values().get("status") {
                    Some(Value::Text(text)) => text.clone(),
                    other => format!("{other:?}"),
                };
                let head: String = status.chars().take(24).collect();
                reporter.say(format!(
                    "pushed revision {:?}, status {head:?} of {} characters",
                    activity.revision(),
                    status.chars().count()
                ));
            }
            Event::State { state, .. } if matches!(state, State::Ended | State::Dismissed) => {
                reporter.say(format!("a push ended the activity: {state:?}"));
                return Ok(());
            }
            _ => {}
        }
    }
    Err("no push ended the activity within 15 minutes".into())
}

// AK-PRIVACY-1, AK-RENDER-17, AK-START-13, AK-START-14
/// What a locked phone shows, in one run with `tour-check` after it (docs/testing.md has the steps). Three activities:
/// a guide with a line marked sensitive and a box whose color follows the appearance; a transient one, which the
/// system ends once the app leaves the foreground; and one scheduled two minutes ahead, which is to begin while the
/// app's code is not running, since devicectl ends the app once it has left the foreground. The person who locks the
/// phone says what the locked screen showed: whether the sensitive line is hidden, and the box's color. The keys carry
/// the scheduled time, which the app keeps, so that `tour-check` reads this run's activities and no earlier one's; the
/// app also keeps the last second its code ran, until that time, so that `tour-check` sees whether it ran past it.
pub(crate) fn tour(reporter: &Reporter) -> Outcome {
    // A run that fails before it schedules leaves nothing that `tour-check` could take for this run.
    keep("tour-at.txt", "")?;
    keep("tour-alive.txt", "")?;
    let kit = prepared(reporter)?;
    for activity in block_on(kit.activities()).map_err(|error| format!("list: {error}"))? {
        if activity.state() == State::Pending && activity.key().starts_with("tour:") {
            block_on(activity.end(End::immediately())).map_err(|error| format!("end: {error}"))?;
            reporter.say(format!("ended a waiting {}", activity.key()));
        }
    }
    let events = kit.events();
    let guide = Layout::new(
        vstack([
            text("Lock the phone, hide your face, and look"),
            text("Secret 1234").sensitive(),
            text("Yellow when light, blue when dark").style("box"),
        ])
        .spacing(8.0),
    )
    .style(
        "box",
        Style::new()
            .padding(8.0)
            .background(Color::adaptive("#FFFF00", "#0000FF")),
    );
    let begins = Instant::now() + SCHEDULED_AFTER;
    let at = epoch_seconds(SystemTime::now() + SCHEDULED_AFTER)?;
    let start = Start::new(guide, values! {}).key(format!("tour:guide:{at}"));
    block_on(kit.start_with(start)).map_err(|error| format!("guide: {error}"))?;
    let brief = Start::new(
        layout(),
        values! { "status" => "Gone once the app leaves", "tone" => "green", "level" => 0.5 },
    )
    .key(format!("tour:transient:{at}"))
    .transient();
    let brief = block_on(kit.start_with(brief)).map_err(|error| format!("transient: {error}"))?;
    let later = Start::new(
        layout(),
        values! { "status" => SCHEDULED_STATUS, "tone" => "blue", "level" => 1.0 },
    )
    .key(format!("tour:scheduled:{at}"))
    .scheduled(
        SystemTime::UNIX_EPOCH + Duration::from_secs(at),
        Alert::new("Scheduled", "It began on its own"),
    );
    let later = block_on(kit.start_with(later)).map_err(|error| format!("schedule: {error}"))?;
    check(
        later.state() == State::Pending,
        format!("the scheduled activity waits, not {:?}", later.state()),
    )?;
    keep("tour-at.txt", &at.to_string())?;
    alive()?;
    reporter.say(format!("scheduled {} for {at}", later.id()));
    while !IN_BACKGROUND.load(Ordering::SeqCst) {
        check(
            Instant::now() < begins,
            "the phone was not locked before the scheduled time",
        )?;
        alive()?;
        thread::sleep(Duration::from_millis(200));
    }
    let left = Instant::now();
    reporter.say("the app left the foreground: end it now");
    // An observation only: a suspended app may hear of the end late or not at all, and `tour-check` judges it.
    let over = state_of(&events, &brief, Duration::from_secs(25), |state| {
        matches!(state, State::Ended | State::Dismissed)
    });
    reporter.say(format!(
        "the transient activity: {over:?}, {:.1?} after the host saw the app leave",
        left.elapsed()
    ));
    // Until the scheduled time, unless the app is ended or suspended first.
    while Instant::now() < begins {
        alive()?;
        thread::sleep(Duration::from_secs(1));
    }
    alive()?;
    Err("the app ran until the scheduled time: end it once it has left the foreground".into())
}

/// Keeps the second this runs at, for `tour-check`.
fn alive() -> Outcome {
    keep(
        "tour-alive.txt",
        &epoch_seconds(SystemTime::now())?.to_string(),
    )
}

// AK-START-13, AK-START-14
/// After `tour`, in a new process once its time has passed: the scheduled activity of that run began, with its
/// content, though the app's code last ran before the scheduled time; and the transient one is gone.
pub(crate) fn tour_check(reporter: &Reporter) -> Outcome {
    let at: u64 = kept("tour-at.txt")?;
    let alive: u64 = kept("tour-alive.txt")?;
    let now = epoch_seconds(SystemTime::now())?;
    check(
        now >= at,
        format!(
            "too early: the scheduled time is {} s away",
            at.saturating_sub(now)
        ),
    )?;
    check(
        alive < at,
        format!(
            "the app ran {} s past the scheduled time",
            alive.saturating_sub(at)
        ),
    )?;
    let kit = ActivityKit::new();
    let listed = block_on(kit.activities()).map_err(|error| format!("list: {error}"))?;
    for activity in &listed {
        reporter.say(format!(
            "listed {} {:?}, status {:?}",
            activity.key(),
            activity.state(),
            activity.values().get("status")
        ));
    }
    let find = |name: &str| {
        let key = format!("tour:{name}:{at}");
        listed.iter().find(|activity| activity.key() == key)
    };
    let began = find("scheduled");
    check(
        began.is_some_and(|activity| {
            activity.state() == State::Active
                && activity.values().get("status") == Some(&Value::from(SCHEDULED_STATUS))
        }),
        format!(
            "the scheduled activity began with its content, not {:?}",
            began.map(|activity| (activity.state(), activity.values().get("status").cloned()))
        ),
    )?;
    let brief = find("transient").map(|activity| activity.state());
    check(
        !matches!(brief, Some(State::Active | State::Stale | State::Pending)),
        format!("the transient activity is gone, not {brief:?}"),
    )
}

// AK-AUTH-3, AK-AUTH-5, AK-PUSH-8
/// While the person turns the app's Live Activities off in Settings, comes back, turns them on and comes back: an
/// event that says they are off, then one that says they are on. Each change of frequent pushes is reported too. It
/// takes a kit of its own and not `prepared`, which needs Live Activities on.
pub(crate) fn tour_settings(reporter: &Reporter) -> Outcome {
    let kit = ActivityKit::new();
    let events = kit.events();
    let mut known = kit.authorization();
    reporter.say(format!("authorization {known:?}"));
    // So that an off is the person's, during the run.
    check(
        known.enabled,
        "Live Activities are off: turn them on, then launch again",
    )?;
    let (mut off, mut on) = (false, false);
    let deadline = Instant::now() + SETTINGS_FOR;
    while Instant::now() < deadline && !on {
        let event = next_event(&events, Duration::from_secs(1), |event| match event {
            Event::Authorization(authorization) => Some(authorization),
            _ => None,
        });
        if let Some(authorization) = event {
            reporter.say(format!("event {authorization:?}"));
            off |= !authorization.enabled;
            on = off && authorization.enabled;
        }
        let now = kit.authorization();
        if now != known {
            reporter.say(format!("authorization now {now:?}"));
            known = now;
        }
    }
    check(off, "no event said Live Activities were turned off")?;
    check(on, "no event said they were turned on again")
}

fn epoch_seconds(time: SystemTime) -> Result<u64, String> {
    time.duration_since(SystemTime::UNIX_EPOCH)
        .map(|since| since.as_secs())
        .map_err(|error| format!("time: {error}"))
}

/// Reads what `keep` wrote under `name`.
fn kept<T: std::str::FromStr>(name: &str) -> Result<T, String> {
    let text = std::fs::read_to_string(documents(name)?)
        .map_err(|error| format!("{name}: {error}; run `tour` first"))?;
    text.trim()
        .parse()
        .map_err(|_| format!("{name}: not a number: {text}"))
}

/// Writes `text` to `Documents/<name>` of the app, where devicectl copies it from.
fn keep(name: &str, text: &str) -> Outcome {
    std::fs::write(documents(name)?, text).map_err(|error| format!("{name}: {error}"))
}

fn documents(name: &str) -> Result<std::path::PathBuf, String> {
    let home = std::env::var_os("HOME").ok_or("no HOME")?;
    Ok(std::path::Path::new(&home).join("Documents").join(name))
}

/// With the Push Notifications capability: a kit that watches the app's push-to-start token (iOS 17.2) writes it to
/// `Documents/apns-start-token.txt` for `examples/apns-sender start`, and reports the activity that a push starts,
/// within 15 minutes.
pub(crate) fn apns_start(reporter: &Reporter) -> Outcome {
    let built = ActivityKit::builder().push_to_start(true).build();
    let kit = cleared(reporter, built.map_err(|error| format!("build: {error}"))?)?;
    let events = kit.events();
    let asked = Instant::now();
    let token = next_event(&events, PUSHES_FOR, |event| match event {
        Event::PushToStartToken { token, .. } => Some(token),
        _ => None,
    })
    .ok_or("ActivityKit gave no push-to-start token within 15 minutes")?;
    reporter.say(format!(
        "the push-to-start token came {:?} after the kit",
        asked.elapsed()
    ));
    keep("apns-start-token.txt", &token.to_string())?;
    reporter.say(format!("push-to-start token {token}"));
    let started = next_event(&events, PUSHES_FOR, |event| match event {
        Event::Started { activity, .. } => Some(activity),
        _ => None,
    })
    .ok_or("no push started an activity within 15 minutes")?;
    reporter.say(format!(
        "a push started {} under the key {:?}, status {:?}",
        started.id(),
        started.key(),
        started.values().get("status")
    ));
    Ok(())
}

/// A line for the Lock Screen and one for StandBy, where a charging iPhone on its side shows the presentation full
/// screen: the person who puts the phone there says which line it shows.
pub(crate) fn standby(reporter: &Reporter) -> Outcome {
    let kit = prepared(reporter)?;
    let layout = Layout::new(vstack([
        text(Bound::key("status")),
        text("On the Lock Screen").unless_fullscreen(),
        text("In StandBy, full screen").when_fullscreen(),
    ]));
    let start = Start::new(layout, values! { "status" => "StandBy check" }).key("host:standby");
    let activity = block_on(kit.start_with(start)).map_err(|error| format!("start: {error}"))?;
    reporter.say(format!("started {}", activity.id()));
    Ok(())
}
