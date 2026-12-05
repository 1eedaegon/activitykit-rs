import XCTest

/// Whether the host app said that its scenario is over, by a Darwin notification, which reaches the test also while the
/// app is in the background.
final class Finished: @unchecked Sendable {
    static let shared = Finished()
    static let name = "io.github.1eedaegon.activitykit.host.finished" as CFString
    private let lock = NSLock()
    private var heard = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return heard }
        set { lock.lock(); heard = newValue; lock.unlock() }
    }
}

/// Drives the Rust scenarios of the host app on a simulator. The app shows the last line a scenario reported under
/// the identifier `status`. Screenshots go to the folder in `AK_SHOTS` (run.sh sets it), else to the runner's Documents.
class HostCase: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "io.github.1eedaegon.activitykit.host")
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() {
        continueAfterFailure = false
    }

    var status: XCUIElement { app.staticTexts["status"] }

    /// Whether the simulator runs at least this iOS. A test asserts a feature from the iOS that has it, and below
    /// that what the crate does instead: the suite runs on the oldest runtime of each such iOS (docs/testing.md).
    func iOS(_ major: Int, _ minor: Int = 0) -> Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0))
    }

    /// Whether the system runs the intent of a button or a toggle: from iOS 17.2 (AK-AUTH-1). Below it the widget
    /// draws their labels.
    var runsIntents: Bool { iOS(17, 2) }

    /// Skips a test that is about nothing but a tap, and otherwise waits until a tap can arrive.
    func needsIntents() throws {
        if !runsIntents { throw XCTSkip("a button's intent needs iOS 17.2") }
        awaitIntents()
    }

    /// Whether the system has run an intent of the app in this run of the tests.
    private static var intentsRun = false

    /// Makes sure, before a test relies on a tap, that the system runs the app's intent. A new simulator's App
    /// Intents daemon starts with an empty database and reads the metadata of every system app before this app's;
    /// until then a tap runs nothing ("There is no metadata for ActivityKitActionIntent"), which took more than four
    /// minutes after the install on a slow Mac. The first test that taps therefore taps a button of the scenario
    /// `intents` until its tap arrives. Below iOS 17.2 there is nothing to wait for.
    func awaitIntents() {
        guard runsIntents, !Self.intentsRun else { return }
        launch("intents")
        waitFor("shown")
        let ready = springboard.buttons["Ready"].firstMatch
        let deadline = Date().addingTimeInterval(480)
        var taps = 0
        repeat {
            goHome()
            showLockScreen(until: "Intents")
            XCTAssertTrue(ready.waitForExistence(timeout: 10), "the Ready button shows on the Lock Screen")
            ready.tap()
            taps += 1
            XCUIDevice.shared.press(.home)
            app.activate()
        } while !waitUntil(20, { status.exists && status.label.hasPrefix("PASS intents") }) && Date() < deadline
        waitFor("PASS intents", timeout: 5)
        print("the system ran the app's intent at tap \(taps)")
        Self.intentsRun = status.exists && status.label.hasPrefix("PASS intents")
    }

    /// Waits until `condition` holds, checking every 0.25 s; false after `timeout`.
    @discardableResult
    func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
    }

    /// Waits until the status starts with `prefix`; a FAIL line of the scenario fails the test at once.
    func waitFor(_ prefix: String, timeout: TimeInterval = 60) {
        var failed: String?
        let found = waitUntil(timeout) {
            guard status.exists else { return false }
            let label = status.label
            if label.hasPrefix("FAIL") { failed = label; return true }
            return label.hasPrefix(prefix)
        }
        if let failed { XCTFail(failed); return }
        if !found { XCTFail("waited \(Int(timeout)) s for \(prefix); the status is \(status.exists ? status.label : "missing")") }
    }

    func launch(_ scenario: String) {
        app.terminate()
        app.launchArguments = ["-scenario", scenario]
        app.launch()
    }

    /// Starts listening for the app's notice that its scenario is over.
    func listenForTheEnd() {
        Finished.shared.value = false
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(Finished.shared).toOpaque(),
                                        { _, _, _, _, _ in Finished.shared.value = true }, Finished.name, nil, .deliverImmediately)
    }

    /// Whether the app said its scenario is over, within `timeout`. The notice arrives on this thread's run loop.
    func heardTheEnd(timeout: TimeInterval) -> Bool {
        defer {
            CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(Finished.shared).toOpaque(),
                                               CFNotificationName(Finished.name), nil)
        }
        return waitUntil(timeout) { Finished.shared.value }
    }

    /// Home, once the app has left the foreground.
    func goHome() {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(waitUntil(10) { app.state != .runningForeground }, "the app leaves the foreground")
    }

    /// Pulls the Lock Screen down over the Home Screen.
    func pullLockScreenDown() {
        let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.01))
        top.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.8)))
    }

    /// Pulls the Lock Screen down until `text` shows, and allows Live Activities if the system asks.
    func showLockScreen(until text: String) {
        pullLockScreenDown(until: text)
        allowLiveActivities()
    }

    /// Pulls the Lock Screen down and waits until `text` shows on it.
    func pullLockScreenDown(until text: String) {
        pullLockScreenDown()
        // A new simulator can take half a minute to draw its first activity, and on an Intel Mac under load it has
        // taken more than 45 s, with the activity in the Dynamic Island all the while.
        let shown = springboard.staticTexts[text].waitForExistence(timeout: 120)
        if !shown {
            // What the Lock Screen holds instead, for the log and the screenshots.
            try? capture("lock-screen-without-" + text.replacingOccurrences(of: " ", with: "-"))
            print("the Lock Screen without \(text):\n\(springboard.debugDescription)")
        }
        XCTAssertTrue(shown, "\(text) shows on the Lock Screen")
    }

    /// The system asks once whether the app may show Live Activities.
    func allowLiveActivities() {
        if allowButton.waitForExistence(timeout: 3) { allowButton.tap() }
    }

    /// The button of the system's question that lets the app go on, in English and in Korean.
    var allowButton: XCUIElement {
        springboard.buttons.matching(NSPredicate(format: "label IN %@", ["Always Allow", "Allow", "항상 허용", "허용"])).firstMatch
    }

    func capture(_ name: String) throws {
        try save(XCUIScreen.main.screenshot(), as: name)
    }

    /// Saves a screenshot in `AK_SHOTS`, run.sh's OUT, or where that cannot be written, as on a phone, in the UI
    /// tests' own documents.
    func save(_ screenshot: XCUIScreenshot, as name: String) throws {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var folder = ProcessInfo.processInfo.environment["AK_SHOTS"].map { URL(fileURLWithPath: $0) } ?? documents
        if (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) == nil { folder = documents }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try screenshot.pngRepresentation.write(to: folder.appendingPathComponent(name + ".png"), options: .atomic)
    }
}

final class HostTests: HostCase {
    /// Start, the bound color turned red, content older than the shown one dropped, Stop tapped on the Lock Screen,
    /// the tap's event in Rust, end.
    // AK-CUSTOM-3, AK-EVENT-1, AK-EVENT-2, AK-EVENT-6, AK-EVENT-8, AK-EVENT-14, AK-KIT-1, AK-RENDER-3, AK-RENDER-10, AK-UPDATE-5, AK-UPDATE-16, AK-WIDGET-1
    func testLockScreenButtonReachesRust() throws {
        try needsIntents()
        launch("lockscreen")
        waitFor("updated")
        goHome()
        showLockScreen(until: "Too loud")
        // Rendering may lag behind: the older content must not show within 2 s either, and the newer one stays.
        XCTAssertFalse(springboard.staticTexts["Old news"].waitForExistence(timeout: 2), "ActivityKit drops content older than the shown one")
        XCTAssertTrue(springboard.staticTexts["Too loud"].exists, "the newer content still shows")
        let stop = springboard.buttons["Stop"].firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 10), "the Stop button shows on the Lock Screen")
        XCTAssertTrue(waitUntil(5) { stop.isHittable }, "the Stop button can be tapped")
        try capture("lock-screen")
        stop.tap()
        XCUIDevice.shared.press(.home)
        app.activate()
        waitFor("PASS lockscreen", timeout: 60)
        try capture("lockscreen-report")
    }

    // AK-UPDATE-16
    /// Content made before the shown one, sent after it, below iOS 17.2: ActivityKit takes no time of the content
    /// there, so nothing tells the system which is older, and the Lock Screen shows it. From 17.2 it is dropped, which
    /// testLockScreenButtonReachesRust asserts.
    func testOlderContentShowsBelowIOS17_2() throws {
        if iOS(17, 2) { throw XCTSkip("from iOS 17.2 ActivityKit drops older content: testLockScreenButtonReachesRust") }
        launch("old-update")
        waitFor("PASS old-update")
        goHome()
        showLockScreen(until: "Old news")
        try capture("old-update")
    }

    // AK-REPLACE-2, AK-REPLACE-4
    /// After a replace and an update that sends the new keys alone, the Lock Screen shows the replaced layout with the
    /// later value, and nothing of the start's.
    func testReplacedLayoutOnTheLockScreen() throws {
        launch("replace")
        waitFor("PASS replace")
        goHome()
        showLockScreen(until: "After replace")
        XCTAssertTrue(springboard.staticTexts["Delivered at 14:05"].waitForExistence(timeout: 30), "the later update shows in the replaced layout")
        XCTAssertFalse(springboard.staticTexts["Before replace"].exists, "the start's layout is gone")
        try capture("replace")
    }

    // AK-ACCESS-3, AK-LINK-5
    /// What the widget tells assistive technologies is on the Lock Screen, a touch still reaches a button inside a
    /// labelled stack, and a tap on a link, or beside it, opens the app with the URL, also one whose scheme is not
    /// the app's: the system hands every URL to the app that owns the activity.
    func testLabelsAndLinksOnTheLockScreen() throws {
        awaitIntents()
        launch("surface")
        // Below iOS 17.2 a button is its label and no tap can come: the scenario is over once the layout shows.
        waitFor(runsIntents ? "shown" : "PASS surface")
        goHome()
        showLockScreen(until: "Surface")
        func labelled(_ label: String) -> XCUIElement {
            springboard.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        }
        // The system reads the activity's elements from the widget's process, which can take a while after it drew.
        let trend = labelled("Trend line").waitForExistence(timeout: 30)
        if !trend {
            try? capture("surface-without-labels")
            print("the Lock Screen without the path's label:\n\(springboard.debugDescription)")
        }
        XCTAssertTrue(trend, "a path is read by its label")
        let level = labelled("Input level")
        XCTAssertTrue(level.waitForExistence(timeout: 10), "a progress view is read by its label")
        XCTAssertEqual(level.value as? String, "40 percent", "and by the value its accessibility binds")
        let row = labelled("Level row")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "a stack with a label is an element of its own")
        // A hidden node is not checked: a UI test lists hidden elements too, in an app as in an activity.
        try capture("surface")
        if runsIntents {
            // The element took the trait of the button it holds: it stands for its children. (The tree a UI test
            // sees lists what is inside an element too, as it lists the text inside a button.)
            XCTAssertEqual(row.elementType, .button, "that stands for the button inside it")
            // The button stands at the trailing end of the labelled stack: a touch there still reaches it.
            row.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            XCUIDevice.shared.press(.home)
            app.activate()
            waitFor("PASS surface", timeout: 60)
        } else {
            XCTAssertNotEqual(row.elementType, .button, "below iOS 17.2 the stack holds a label and no button")
            XCUIDevice.shared.press(.home)
        }
        let taps = [("Open details", "activitykit-host://opened?from=link"), ("Surface", "activitykit-host://opened?from=activity"),
                    ("Open web", "https://example.com/activitykit")]
        for (label, url) in taps {
            goHome()
            showLockScreen(until: "Surface")
            let target = labelled(label)
            XCTAssertTrue(target.waitForExistence(timeout: 10), "\(label) shows on the Lock Screen")
            target.tap()
            XCTAssertTrue(app.staticTexts["URL \(url)"].waitForExistence(timeout: 20), "a tap on \(label) opens the app with \(url)")
        }
        try capture("surface-report")
    }

    // AK-PLATFORM-1, AK-START-7
    /// On a system below iOS 16.1 the app, built for iOS 15.0, runs, and the crate answers `Unsupported`: iOS 16.0
    /// has no ActivityKit, which the bridge links weakly. From 16.1 every other test shows what the crate does.
    func testOlderSystemsAnswerUnsupported() throws {
        if iOS(16, 1) { throw XCTSkip("from iOS 16.1 the crate runs activities") }
        launch("unsupported")
        waitFor("PASS unsupported")
        try capture("unsupported")
    }

    // AK-ACCESS-3
    /// What a layout tells assistive technologies, read in an app through UIKit's accessibility protocols, where a UI
    /// test's own tree would list hidden elements too (the preview app draws the Lock Screen tree with the package's
    /// view): a hidden node and everything inside it is not there, a node with a label is read by it, and a stack
    /// with a label is one element.
    func testHiddenNodesAreNotRead() throws {
        let preview = XCUIApplication(bundleIdentifier: "io.github.1eedaegon.activitykit.host.preview")
        let lockScreen = #"{"type":"vstack","children":["#
            + #"{"type":"symbol","name":"star.fill","accessibility":{"label":"Favorite"}},"#
            + #"{"type":"symbol","name":"circle.fill","accessibility":{"hidden":true}},"#
            + #"{"type":"text","value":"Shown"},"#
            + #"{"type":"hstack","accessibility":{"hidden":true},"children":[{"type":"text","value":"Secret"},{"type":"symbol","name":"bolt.fill"}]},"#
            + #"{"type":"hstack","accessibility":{"label":"Level row"},"children":[{"type":"text","value":"Inside"},{"type":"text","value":"Also inside"}]},"#
            // The hidden symbol again, not hidden: it is read, by the name the system gives it.
            + #"{"type":"symbol","name":"circle.fill"}"#
            + #"]}"#
        let layout = #"{"activityKey":"preview:spoken","schemaVersion":2,"fallback":"none","layout":{"lockScreen":\#(lockScreen)},"snapshot":{"revision":0,"values":{}}}"#
        preview.terminate()
        preview.launchEnvironment = ["AK_LAYOUT": layout, "AK_MODE": "spoken"]
        preview.launch()
        let read = preview.buttons["read"]
        XCTAssertTrue(read.waitForExistence(timeout: 30), "the preview draws the layout")
        // The system builds the tree of a SwiftUI view for assistive technologies when one asks, which a UI test does.
        let report = preview.staticTexts["spoken"]
        XCTAssertTrue(waitUntil(20) {
            read.tap()
            return report.label.contains("Shown")
        }, "the preview reads the elements: \(report.label)")
        let labels = report.label.replacingOccurrences(of: "spoken: ", with: "").components(separatedBy: "|")
        print("the elements read: \(labels)")
        try capture("spoken")
        let circle = labels.last ?? ""
        XCTAssertEqual(labels, ["Favorite", "Shown", "Level row", circle],
                       "the hidden symbol, the hidden stack and its children are not read; the labelled stack is one element")
        XCTAssertFalse(circle.isEmpty || ["Favorite", "Shown", "Level row"].contains(circle), "and the same symbol shown is read, as \(circle)")
        preview.terminate()
    }

    // AK-RENDER-16, AK-WIDGET-1, AK-STANDBY-2
    /// A layout with every node type draws on the Lock Screen, and its button reaches Rust. Below iOS 17.2 the
    /// button is its label. On iOS 17 it is the test that the widget draws at all (AK-STANDBY-2).
    func testEveryNodeTypeDraws() throws {
        awaitIntents()
        launch("every-node")
        waitFor(runsIntents ? "shown" : "PASS every-node")
        goHome()
        showLockScreen(until: "Every node")
        guard runsIntents else {
            XCTAssertTrue(springboard.staticTexts["Tap"].waitForExistence(timeout: 10), "below iOS 17.2 the button's label shows")
            XCTAssertFalse(springboard.buttons["Tap"].exists, "and nothing to tap")
            try capture("every-node")
            return
        }
        let tap = springboard.buttons["Tap"].firstMatch
        XCTAssertTrue(tap.waitForExistence(timeout: 10), "its button shows")
        XCTAssertTrue(waitUntil(5) { tap.isHittable }, "its button can be tapped")
        try capture("every-node")
        tap.tap()
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        waitFor("PASS every-node", timeout: 60)
    }

    // AK-START-10, AK-START-11
    /// A start from the background reaches ActivityKit, which refuses it; the crate reports NotForeground. The app says
    /// by a Darwin notification when the scenario is over.
    func testBackgroundStartIsNotForeground() throws {
        launch("background-start")
        waitFor("waiting")
        listenForTheEnd()
        goHome()
        XCTAssertTrue(heardTheEnd(timeout: 60), "the scenario finishes in the background")
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        waitFor("PASS background-start", timeout: 30)
    }

    // AK-START-14
    /// A scheduled start is pending until its time, holds its key and takes no update, and is then active and on the
    /// Lock Screen with the content of its start.
    func testScheduledStart() throws {
        launch("scheduled-start")
        waitFor("PASS scheduled-start", timeout: 150)
        // Below iOS 26 the scenario asserted the refusal, and nothing was started.
        guard iOS(26) else { return }
        goHome()
        showLockScreen(until: "Soon")
        try capture("scheduled-start")
    }

    // AK-SMALL-1, AK-SMALL-2
    /// A layout with a small region starts with nothing degraded, since the host's widget draws the small family. What
    /// the widget draws for a family is seen in the preview app, where an app can set the family: the small region,
    /// the compact parts of a layout without one, and the Lock Screen tree for the medium family.
    func testSmallFamily() throws {
        // Below iOS 18 the family does not exist, and the scenario's layout would be degraded.
        guard #available(iOS 18.0, *) else { throw XCTSkip("the small family needs iOS 18") }
        launch("small-region")
        waitFor("PASS small-region")
        try capture("small-report")

        let preview = XCUIApplication(bundleIdentifier: "io.github.1eedaegon.activitykit.host.preview")
        func draw(_ layout: String, family: String) {
            preview.terminate()
            preview.launchEnvironment = ["AK_LAYOUT": layout, "AK_FAMILY": family]
            preview.launch()
            let drawn = preview.staticTexts["family \(family)"].waitForExistence(timeout: 30)
            XCTAssertTrue(drawn, "the preview draws for the \(family) family, and says: \(preview.staticTexts["status"].firstMatch.label)")
        }
        func shows(_ text: String) -> Bool { preview.staticTexts[text].exists }
        let island = #""island":{"compactLeading":{"type":"text","value":"Lead"},"compactTrailing":{"type":"text","value":"Trail"}}"#
        let small = #""small":{"type":"hstack","children":[{"type":"symbol","name":"mic.fill"},{"type":"text","bind":"status"}]}"#
        func layout(_ regions: String) -> String {
            #"{"activityKey":"preview:1","schemaVersion":2,"fallback":"none","layout":{"lockScreen":{"type":"text","value":"On the Lock Screen"},"#
                + regions + #"},"snapshot":{"revision":0,"values":{"status":"On the wrist"}}}"#
        }

        draw(layout(small + "," + island), family: "small")
        XCTAssertTrue(shows("On the wrist"), "the small family draws the small region")
        XCTAssertFalse(shows("On the Lock Screen") || shows("Lead") || shows("Trail"), "and nothing of the other regions")
        try capture("small-family")

        draw(layout(small + "," + island), family: "medium")
        XCTAssertTrue(shows("On the Lock Screen"), "the medium family draws the Lock Screen tree")
        XCTAssertFalse(shows("On the wrist") || shows("Lead"), "and not the small region")

        draw(layout(island), family: "small")
        XCTAssertTrue(shows("Lead") && shows("Trail"), "a layout without a small region draws its compact parts for the small family")
        XCTAssertFalse(shows("On the Lock Screen"), "and not the Lock Screen tree")
        try capture("small-family-compact")
        preview.terminate()
    }

    // AK-STALE-1
    /// A layout follows staleness: the Lock Screen shows the line for fresh content and then, its stale date passed,
    /// the line for stale content, with no update and with the app ended. ActivityKit then lists the activity as stale,
    /// and an update without a stale date brings the first line back.
    func testStaleContentChangesTheLockScreen() throws {
        if !iOS(16, 2) { throw XCTSkip("iOS 16.1 has no stale date: its content never goes stale") }
        launch("stale-start")
        waitFor("PASS stale-start")
        goHome()
        showLockScreen(until: "Fresh")
        XCTAssertFalse(springboard.staticTexts["Out of date"].exists, "fresh content draws no node for stale content")
        try capture("stale-fresh")
        // The change is the system's and the widget's: the app does not run while the date passes.
        app.terminate()
        let turned = springboard.staticTexts["Out of date"].waitForExistence(timeout: 180)
        try capture("stale-out-of-date")
        XCTAssertTrue(turned, "once the stale date has passed, the node for stale content shows")
        XCTAssertTrue(waitUntil(5) { !springboard.staticTexts["Fresh"].exists }, "and the node for fresh content is gone")
        XCUIDevice.shared.press(.home)
        launch("stale-check")
        waitFor("PASS stale-check")
        try capture("stale-report")
        goHome()
        showLockScreen(until: "Fresh")
        XCTAssertFalse(springboard.staticTexts["Out of date"].exists, "an update makes the content fresh again")
    }

    // AK-START-13, AK-ALERT-1
    /// ActivityKit takes an alert with a named sound and a transient start. The scenario reports what the system did
    /// with that activity after the app left the foreground.
    func testStartOptions() throws {
        launch("start-options")
        // Below iOS 18 the scenario asserted that a transient start is refused, after the alert.
        guard iOS(18) else { return waitFor("PASS start-options", timeout: 120) }
        waitFor("transient", timeout: 120)
        listenForTheEnd()
        goHome()
        XCTAssertTrue(heardTheEnd(timeout: 60), "the scenario finishes in the background")
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        waitFor("PASS start-options", timeout: 30)
        try capture("start-options-report")
    }

    // AK-TOGGLE-1, AK-RENDER-19
    /// A toggle on the Lock Screen shows its flag; a tap reaches Rust with the state asked for, and the app's update
    /// moves the switch. Its layout is narrower than the card, where iOS 17 found no control under a tap until the
    /// widget took the card's width for the content.
    func testToggleAsksForTheOtherState() throws {
        awaitIntents()
        launch("toggle")
        waitFor(runsIntents ? "shown" : "PASS toggle")
        goHome()
        showLockScreen(until: "Toggles")
        guard runsIntents else {
            XCTAssertTrue(springboard.staticTexts["Mute"].waitForExistence(timeout: 30), "below iOS 17.2 the toggle's label shows")
            XCTAssertFalse(springboard.switches["Mute"].exists, "and no switch")
            try capture("toggle-label")
            return
        }
        let toggle = springboard.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Mute")).firstMatch
        let shown = toggle.waitForExistence(timeout: 30)
        if !shown {
            try? capture("toggle-missing")
            print("the Lock Screen without the toggle:\n\(springboard.debugDescription)")
        }
        XCTAssertTrue(shown, "the toggle shows on the Lock Screen")
        XCTAssertEqual(toggle.elementType, .switch, "as a switch")
        XCTAssertEqual(toggle.value as? String, "0", "that is off, like its flag")
        try capture("toggle-off")
        toggle.tap()
        XCUIDevice.shared.press(.home)
        app.activate()
        waitFor("muted true", timeout: 60)
        goHome()
        showLockScreen(until: "Toggles")
        XCTAssertTrue(toggle.waitForExistence(timeout: 30), "the toggle is still there")
        XCTAssertTrue(waitUntil(15) { toggle.value as? String == "1" }, "and on, once the app set the flag")
        try capture("toggle-on")
        toggle.tap()
        XCUIDevice.shared.press(.home)
        app.activate()
        waitFor("PASS toggle", timeout: 60)
    }

    // AK-KIT-3, AK-LIST-4
    /// With redacted receipts the file keeps no values; after a relaunch the list gives the values ActivityKit shows.
    func testRedactedReceiptsAfterRelaunch() throws {
        launch("redacted-start")
        waitFor("PASS redacted-start")
        app.terminate()
        launch("redacted-check")
        waitFor("PASS redacted-check")
        try capture("redacted-report")
    }

    // AK-PUSH-1, AK-PUSH-6
    /// In the simulator, which has no APNs, a start that asks for a push token fails after the call wait and leaves
    /// nothing; the app's own update of a plain activity does not come back as `Event::Updated`.
    func testAStartWithAPushTokenNeedsAPNs() throws {
        launch("push-start")
        waitFor("PASS push-start", timeout: 60)
        try capture("push-start")
    }

    // AK-EVENT-15
    /// A tap on the Lock Screen while the app is not running launches it in the background; the tap reaches Rust,
    /// whose handler updates the activity, and the intent is acknowledged after the handler.
    func testATapLaunchesTheApp() throws {
        try needsIntents()
        launch("cold-tap-start")
        waitFor("PASS cold-tap-start")
        // The widget draws the activity in its own process: give it a moment before the app dies.
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        app.terminate()
        XCTAssertTrue(waitUntil(10) { app.state == .notRunning }, "the app is killed")
        listenForTheEnd()
        showLockScreen(until: "Waiting")
        let stop = springboard.buttons["Stop"].firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 10), "the Stop button shows on the Lock Screen")
        XCTAssertTrue(waitUntil(5) { stop.isHittable }, "the Stop button can be tapped")
        stop.tap()
        XCTAssertTrue(springboard.staticTexts["Launched"].waitForExistence(timeout: 30), "the launched app's handler updated the activity")
        try capture("cold-tap")
        XCTAssertTrue(heardTheEnd(timeout: 30), "the scenario finishes in the background")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        waitFor("PASS cold-tap", timeout: 30)
    }

    // AK-EVENT-16
    /// A tap on the Lock Screen while the app is not running, in a launch that makes its kit only after the tap's
    /// intent has given up: the tap was kept, and the kit's first subscriber gets it late.
    func testATapTheAppDidNotTakeComesLate() throws {
        try needsIntents()
        launch("late-tap-start")
        waitFor("PASS late-tap-start")
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        app.terminate()
        XCTAssertTrue(waitUntil(10) { app.state == .notRunning }, "the app is killed")
        showLockScreen(until: "Waiting")
        let stop = springboard.buttons["Stop"].firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 10), "the Stop button shows on the Lock Screen")
        XCTAssertTrue(waitUntil(5) { stop.isHittable }, "the Stop button can be tapped")
        stop.tap()
        // The launch makes its kit 8 s late; the system may suspend the app before that, and this brings it back.
        RunLoop.current.run(until: Date().addingTimeInterval(12))
        XCUIDevice.shared.press(.home)
        app.activate()
        waitFor("PASS late-tap", timeout: 60)
        try capture("late-tap")
    }

    /// After the process ends, `activities()` finds the activity at its accepted revision, and its handle continues.
    // AK-HANDLE-1, AK-LIST-1, AK-START-3, AK-PLATFORM-2
    func testActivitiesAfterRelaunch() throws {
        launch("relaunch-start")
        waitFor("PASS relaunch-start")
        app.terminate()
        launch("relaunch-check")
        waitFor("PASS relaunch-check")
        try capture("relaunch-report")
    }
}
