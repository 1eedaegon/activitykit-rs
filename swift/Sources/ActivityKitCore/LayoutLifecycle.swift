import Foundation
#if canImport(ActivityKitShared)
import ActivityKitShared
#endif

/// A layout activity as the system reports it.
public struct LayoutActivity: Sendable {
    public let id: String
    public let attributes: LiveActivityLayoutAttributes
    public let snapshot: LayoutSnapshot
    public let state: String
    /// What the widget leaves out, such as `layout.custom.<name>` for a custom view the app does not register.
    public let degradedFeatures: [String]
    /// The content's relevance score, when the backend knows it.
    public let relevance: Double?
    public init(id: String, attributes: LiveActivityLayoutAttributes, snapshot: LayoutSnapshot, state: String, degradedFeatures: [String] = [],
                relevance: Double? = nil) {
        self.id = id; self.attributes = attributes; self.snapshot = snapshot; self.state = state; self.degradedFeatures = degradedFeatures
        self.relevance = relevance
    }
    public var record: LayoutActivityRecord {
        LayoutActivityRecord(id: id, activityKey: attributes.activityKey, schemaVersion: attributes.schemaVersion, snapshot: snapshot, state: state,
                             degradedFeatures: degradedFeatures, relevance: relevance)
    }
}

/// The result of the layout commands. It does not echo the layout.
public struct LayoutActivityRecord: Encodable, Sendable {
    public let id: String
    public let activityKey: String
    public let schemaVersion: Int
    public let snapshot: LayoutSnapshot
    public let state: String
    public let degradedFeatures: [String]
    /// The relevance score of the content; absent when only a receipt knows the activity.
    public let relevance: Double?
    init(id: String, activityKey: String, schemaVersion: Int, snapshot: LayoutSnapshot, state: String, degradedFeatures: [String] = [],
         relevance: Double? = nil) {
        // Rust reads the content alone: the layout stays in ActivityKit.
        self.id = id; self.activityKey = activityKey; self.schemaVersion = schemaVersion; self.snapshot = snapshot.with(document: nil)
        self.state = state; self.degradedFeatures = degradedFeatures; self.relevance = relevance
    }
}

@MainActor
public protocol LayoutActivityBackend: AnyObject {
    func preflightStart() throws
    /// Throws CONFIGURATION_REQUIRED unless a widget extension built from the layout template is embedded.
    func preflightLayoutWidget() throws
    func list() async -> [LayoutActivity]
    func start(_ attributes: LiveActivityLayoutAttributes, snapshot: LayoutSnapshot) async throws -> LayoutActivity
    func update(_ activity: LayoutActivity, snapshot: LayoutSnapshot) async throws -> LayoutActivity
    /// Ends the activity with `activity.snapshot` as its final content.
    func end(_ activity: LayoutActivity, policy: EndPolicy) async throws -> LayoutActivity
    /// Ends the activity without new content, so the system keeps what it last published.
    func endKeepingContent(_ activity: LayoutActivity, policy: EndPolicy) async throws -> LayoutActivity
}

extension LayoutActivityBackend {
    /// A backend that does not implement it ends with `activity.snapshot`.
    public func endKeepingContent(_ activity: LayoutActivity, policy: EndPolicy) async throws -> LayoutActivity {
        try await end(activity, policy: policy)
    }
}

/// The layout-widget start preflight: an embedded app extension whose Info.plist sets
/// `ActivityKitLayout` to the integer 2.
public enum LayoutWidgetPreflight {
    public static let infoKey = "ActivityKitLayout"
    public static let version = 2

    /// `plugIns` is the app's `Bundle.main.builtInPlugInsURL`.
    public static func check(plugIns: URL?) throws {
        let bundles = plugIns.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []
        guard bundles.contains(where: isLayoutWidget) else {
            throw ActivityFailure("CONFIGURATION_REQUIRED", "Embed a widget extension built from the layout template.")
        }
    }

    /// The Info.plist of every embedded layout widget extension.
    private static func layoutWidgets(plugIns: URL?) -> [[String: Any]] {
        let bundles = plugIns.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []
        return bundles.compactMap(info).filter { $0[infoKey] as? Int == version }
    }

    private static func isLayoutWidget(_ bundle: URL) -> Bool { info(bundle)?[infoKey] as? Int == version }

    /// Whether an embedded layout widget draws the small family: its Info.plist sets `ActivityKitSmallFamily` to true.
    public static func drawsSmallFamily(plugIns: URL?) -> Bool { layoutWidgets(plugIns: plugIns).contains(where: LayoutSmallFamily.isOn) }

    private static func info(_ bundle: URL) -> [String: Any]? {
        guard bundle.pathExtension == "appex", let data = try? Data(contentsOf: bundle.appendingPathComponent("Info.plist")) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    /// The folder for `write_image`, created when missing: `activitykit/images` in the container of the App Group
    /// that the layout widget's Info.plist names. `container` is `FileManager.containerURL(forSecurityApplicationGroupIdentifier:)`.
    public static func imageFolder(plugIns: URL?, container: (String) -> URL?) throws -> URL {
        guard let group = layoutWidgets(plugIns: plugIns).lazy.compactMap({ $0[LayoutImageFolder.infoKey] as? String }).first, !group.isEmpty else {
            throw ActivityFailure("CONFIGURATION_REQUIRED", "The widget extension names no App Group under ActivityKitAppGroup.")
        }
        guard let folder = LayoutImageFolder.url(group: group, container: container) else {
            throw ActivityFailure("CONFIGURATION_REQUIRED", "The app has no container for the App Group of the widget extension.")
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch { throw ActivityFailure("NATIVE_ERROR", "The image folder could not be created.") }
        return folder
    }
}

/// The custom views that the app registers in its subclass of `ActivityKitCustomViewRegistry`, which is compiled into the app
/// target as well as into the widget extension. The bridge reads the names from the Objective-C class `ActivityKitCustomViews`.
public enum CustomViewCatalog {
    public static let className = "ActivityKitCustomViews"

    /// The registered names, or nil when the app has no such class.
    public static func names(className: String = className) -> Set<String>? {
        guard let registry = NSClassFromString(className) as? NSObject.Type else { return nil }
        let selector = NSSelectorFromString("viewNames")
        guard registry.responds(to: selector), let names = registry.perform(selector)?.takeUnretainedValue() as? [String] else { return nil }
        return Set(names)
    }
}

extension LayoutActivity: LifecycleActivity {
    typealias Attributes = LiveActivityLayoutAttributes
    static let schemaVersion = 2
    static let instancePrefix = "la-ios-layout-"
    static func content(_ snapshot: LayoutSnapshot) -> StoredReceipt.Content { .layout(snapshot) }
    static func snapshot(in content: StoredReceipt.Content) -> LayoutSnapshot? {
        if case .layout(let snapshot) = content { return snapshot } else { return nil }
    }
    static func revision(of snapshot: LayoutSnapshot) -> Int64 { snapshot.revision }
    static func sameContent(_ one: LayoutSnapshot, _ other: LayoutSnapshot) -> Bool { one.content == other.content }
    static func digest(of snapshot: LayoutSnapshot) throws -> String { try ReceiptDigest.of(snapshot.content) }
    static func record(_ entry: StoredReceipt) -> LayoutActivityRecord {
        LayoutActivityRecord(id: entry.id, activityKey: entry.summary.activityKey, schemaVersion: entry.summary.schemaVersion,
                             snapshot: snapshot(in: entry.content) ?? LayoutSnapshot(revision: entry.revision, values: [:]), state: entry.state)
    }
    var summary: ReceiptSummary {
        ReceiptSummary(activityKey: attributes.activityKey, schemaVersion: attributes.schemaVersion, fingerprint: attributes.initialFingerprint)
    }
    func with(snapshot: LayoutSnapshot, state: String) -> LayoutActivity {
        LayoutActivity(id: id, attributes: attributes, snapshot: snapshot, state: state, degradedFeatures: degradedFeatures, relevance: relevance)
    }
}

extension LifecycleBackend where Activity == LayoutActivity {
    init(_ backend: LayoutActivityBackend) {
        self.init(preflight: { try backend.preflightStart(); try backend.preflightLayoutWidget() }, list: { await backend.list() },
                  start: { try await backend.start($0, snapshot: $1) }, update: { try await backend.update($0, snapshot: $1) },
                  end: { try await backend.end($0, policy: $1) }, endKeepingContent: { try await backend.endKeepingContent($0, policy: $1) })
    }
}

/// The lifecycle of layout activities.
@MainActor
public final class LayoutActivityController {
    private let lifecycle: ActivityLifecycle<LayoutActivity>
    /// The measure of each activity's attributes that an update or an end with content needed in this process.
    private var measures: [String: LayoutAttributesMeasure] = [:]
    /// How many activities' attributes are kept measured, and how often any were measured: for the tests.
    var measuredActivities: Int { measures.count }
    private(set) var measurements = 0
    public init(backend: LayoutActivityBackend, store: FileReceiptStore? = nil) {
        lifecycle = ActivityLifecycle(backend: LifecycleBackend(backend), storage: store.map { .file($0) } ?? .memory())
    }

    public func start(_ request: LayoutRequest) async throws -> LayoutActivityRecord {
        try request.validate()
        return try await lifecycle.start(key: request.activityKey, fingerprint: request.fingerprint, snapshot: request.snapshot) { id in
            let attributes = try LiveActivityLayoutAttributes(request: request, instanceID: id)
            try PayloadLimit.check(attributes: attributes, snapshot: request.snapshot)
            return attributes
        }
    }

    /// The values must keep the keys and types of the content shown and satisfy the layout shown: the start's, or the
    /// one a replace brought, which every later content carries. A replace brings a layout and values of its own,
    /// checked as a start is.
    public func update(_ request: LayoutUpdateRequest) async throws -> LayoutActivityRecord {
        try request.validate()
        return try await lifecycle.update(id: request.id, content: { request.content(after: $0.snapshot) },
            validate: { activity, snapshot in
                if request.document != nil { return }
                try self.validate(snapshot, replacing: activity)
            },
            check: { _, snapshot in try PayloadLimit.check(state: snapshot) })
    }

    /// Final content must keep the keys and types of the content shown and satisfy the layout shown, as an update
    /// does, and keeps that layout.
    public func end(_ request: LayoutEndRequest) async throws -> LayoutActivityRecord {
        try request.validate()
        let content = request.snapshot.map { snapshot in
            ActivityLifecycle<LayoutActivity>.FinalContent(snapshot: { snapshot.with(document: $0.snapshot.document) },
                validate: { activity, content in try self.validate(content, replacing: activity) },
                check: { _, content in try PayloadLimit.check(state: content) })
        }
        // Also when the end fails after the system ended the activity. An activity that the system or the person
        // ends keeps its few bytes here until the process ends.
        defer { measures[request.id] = nil }
        return try await lifecycle.end(id: request.id, policy: request.policy, content: content)
    }

    /// New content against the activity's shown content and layout; the weight of a replaced layout is its own.
    private func validate(_ snapshot: LayoutSnapshot, replacing activity: LayoutActivity) throws {
        let shown = activity.attributes.document(for: activity.snapshot)
        try snapshot.validate(replacing: activity.snapshot, in: shown,
                              documentWeight: activity.snapshot.document?.weight ?? self.measure(activity).documentWeight)
    }

    /// The measure of an activity's attributes, taken at the first update or end with content that needs it.
    private func measure(_ activity: LayoutActivity) -> LayoutAttributesMeasure {
        if let known = measures[activity.id] { return known }
        let measure = LayoutAttributesMeasure(activity.attributes)
        measures[activity.id] = measure
        measurements += 1
        return measure
    }

    public func list() async throws -> [LayoutActivityRecord] {
        try await lifecycle.list()
    }
}
