import Foundation

public enum LayoutHorizontalAlignment: String, Codable, Sendable, LayoutWire { case leading, center, trailing }
public enum LayoutVerticalAlignment: String, Codable, Sendable, LayoutWire { case top, center, bottom, firstTextBaseline }
public enum LayoutAnchor: String, Codable, Sendable, LayoutWire {
    case center, leading, trailing, top, bottom, topLeading, topTrailing, bottomLeading, bottomTrailing
}
public enum LayoutSymbolRendering: String, Codable, Sendable, LayoutWire { case monochrome, hierarchical, palette, multicolor }
public enum LayoutContentMode: String, Codable, Sendable, LayoutWire { case fit, fill }
public enum LayoutMeterKind: String, Codable, Sendable, LayoutWire { case linear, circular }
public enum LayoutFontName: String, Codable, Sendable, LayoutWire {
    case largeTitle, title, title2, title3, headline, subheadline, body, callout, footnote, caption, caption2
}
public enum LayoutFontWeight: String, Codable, Sendable, LayoutWire {
    case ultraLight, thin, light, regular, medium, semibold, bold, heavy, black
}
public enum LayoutFontDesign: String, Codable, Sendable, LayoutWire { case `default`, rounded, serif, monospaced }
public enum LayoutButtonStyle: String, Codable, Sendable, LayoutWire { case automatic, bordered, borderedProminent, plain }
/// How the content of a node changes from one update to the next.
public enum LayoutContentTransition: String, Codable, Sendable, LayoutWire { case numericText, numericTextDown, opacity, interpolate, identity }
/// How a node comes and goes when its condition shows or hides it.
public enum LayoutTransition: String, Codable, Sendable, LayoutWire {
    case opacity, slide, moveTop, moveBottom, moveLeading, moveTrailing, pushTop, pushBottom, pushLeading, pushTrailing
}
/// `sensitive`: the system hides the node's content on a locked device when the person asked for that.
public enum LayoutPrivacy: String, Codable, Sendable, LayoutWire { case sensitive }
/// A region of the expanded Dynamic Island, as its options name it.
public enum LayoutExpandedRegionName: String, Codable, Sendable, LayoutWire { case leading, trailing, center, bottom }
public enum LayoutSemanticColor: String, Codable, Sendable {
    case primary, secondary, accent, red, orange, yellow, green, mint, teal, cyan, blue, indigo, purple, pink, brown, white, black, gray, clear
}

/// One entry of the values map: a string, a number or a boolean.
public enum LayoutValue: Codable, Hashable, Sendable, LayoutWire {
    case string(String)
    case number(Double)
    case bool(Bool)

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else { self = .number(try container.decode(Double.self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        }
    }
    /// Match the wire contract: strings are equal when their UTF-8 bytes are.
    public static func == (lhs: LayoutValue, rhs: LayoutValue) -> Bool {
        switch (lhs, rhs) {
        case let (.string(left), .string(right)): return left.utf8.elementsEqual(right.utf8)
        case let (.number(left), .number(right)): return left == right
        case let (.bool(left), .bool(right)): return left == right
        default: return false
        }
    }
    var wireWeight: Int {
        switch self {
        case .string(let value): return value.wireWeight
        case .number(let value): return value.wireWeight
        case .bool(let value): return value.wireWeight
        }
    }
}

/// The content state of a layout activity. `timestamp` is when the content was made, in epoch milliseconds; ActivityKit
/// (iOS 17.2) drops content older than what it shows. `document` is a layout that replaced the start's: ActivityKit
/// never changes the attributes, so every content after a replace carries it, as `layout` and `styles` beside the
/// values; without it the widget draws the start's layout.
public struct LayoutSnapshot: Codable, Hashable, Sendable {
    public let revision: Int64
    public let values: [String: LayoutValue]
    public let staleAt: Int64?
    public let timestamp: Int64?
    public let document: LayoutDocument?
    public init(revision: Int64, values: [String: LayoutValue], staleAt: Int64? = nil, timestamp: Int64? = nil,
                document: LayoutDocument? = nil) {
        self.revision = revision; self.values = values; self.staleAt = staleAt; self.timestamp = timestamp
        self.document = document
    }
    /// The content without its timestamp: when content was made is not part of it, so a repeat of the same content
    /// made later is the same.
    public var content: LayoutSnapshot { LayoutSnapshot(revision: revision, values: values, staleAt: staleAt, document: document) }
    /// The same content with `document` as its layout.
    public func with(document: LayoutDocument?) -> LayoutSnapshot {
        LayoutSnapshot(revision: revision, values: values, staleAt: staleAt, timestamp: timestamp, document: document)
    }
    public init(from decoder: Decoder) throws {
        var object = try LayoutReader(decoder)
        revision = try object.need("revision"); values = try object.need("values"); staleAt = try object.take("staleAt")
        timestamp = try object.take("timestamp")
        let layout: LayoutRegions? = try object.take("layout")
        let styles: [String: LayoutStyle]? = try object.take("styles")
        // The snapshot of a request carries no layout: a replace gives it beside the snapshot. A widget reads styles
        // without a layout as no layout.
        if object.isStrict, layout != nil || styles != nil { throw LayoutReader.mismatch }
        document = layout.map { LayoutDocument(layout: $0, styles: styles) }
        try object.finish()
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: LayoutMemberKey.self)
        try container.encode(revision, forKey: LayoutMemberKey("revision"))
        try container.encode(values, forKey: LayoutMemberKey("values"))
        try container.encodeIfPresent(staleAt, forKey: LayoutMemberKey("staleAt"))
        try container.encodeIfPresent(timestamp, forKey: LayoutMemberKey("timestamp"))
        try container.encodeIfPresent(document?.layout, forKey: LayoutMemberKey("layout"))
        try container.encodeIfPresent(document?.styles, forKey: LayoutMemberKey("styles"))
    }
    /// Equal content has the same layout too, or a replace would pass for a repeat. The hash leaves the layout out,
    /// which equal states still agree on.
    public static func == (one: LayoutSnapshot, other: LayoutSnapshot) -> Bool {
        one.revision == other.revision && one.values == other.values && one.staleAt == other.staleAt
            && one.timestamp == other.timestamp && LayoutDocument.same(one.document, other.document)
    }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(revision); hasher.combine(values); hasher.combine(staleAt); hasher.combine(timestamp)
    }
}

/// A semantic name or a hex string, or one hex string per appearance.
public enum LayoutColor: Codable, Sendable, Equatable, LayoutWire {
    case single(String)
    case pair(light: String, dark: String)

    public init(from decoder: Decoder) throws {
        if let value = try? decoder.singleValueContainer().decode(String.self) { self = .single(value); return }
        var object = try LayoutReader(decoder)
        self = .pair(light: try object.need("light"), dark: try object.need("dark"))
        try object.finish()
    }
    public func encode(to encoder: Encoder) throws {
        switch self {
        case .single(let value): try value.encode(to: encoder)
        case let .pair(light, dark): try LayoutColorPair(light: light, dark: dark).encodeMembers(to: encoder)
        }
    }
    var wireWeight: Int {
        switch self {
        case .single(let value): return value.wireWeight
        case let .pair(light, dark): return LayoutColorPair(light: light, dark: dark).wireWeight
        }
    }
}
private struct LayoutColorPair: LayoutObject {
    let light: String, dark: String
    var members: LayoutMembers { [("light", light), ("dark", dark)] }
    func encode(to encoder: Encoder) throws { try encodeMembers(to: encoder) }
}

/// A literal, or the key of a value that the member reads on every render: `{"bind": "<key>"}` on the wire.
/// The members that can be bound are `color`, `background`, `tint`, `opacity`, `size`, `weight` and `cornerRadius`
/// of a style, the `background`, `keyline` and `url` of a layout, the `url` of a link, and the `label`, `value` and
/// `hint` of a node's accessibility.
public enum LayoutBindable<Value: Codable & Sendable>: Codable, Sendable {
    case literal(Value)
    case bound(String)

    public init(from decoder: Decoder) throws {
        if let binding = try? LayoutBinding(from: decoder) { self = .bound(binding.bind); return }
        self = .literal(try Value(from: decoder))
    }
    public func encode(to encoder: Encoder) throws {
        switch self {
        case .literal(let value): try value.encode(to: encoder)
        case .bound(let key): try LayoutBinding(bind: key).encodeMembers(to: encoder)
        }
    }
    /// The literal, or nil when the member is bound.
    public var literal: Value? {
        if case .literal(let value) = self { return value } else { return nil }
    }
    /// The value key, or nil when the member is a literal.
    public var key: String? {
        if case .bound(let key) = self { return key } else { return nil }
    }
}
extension LayoutBindable: Equatable where Value: Equatable {}
extension LayoutBindable: LayoutWire where Value: LayoutWire {
    var wireWeight: Int {
        switch self {
        case .literal(let value): return value.wireWeight
        case .bound(let key): return LayoutBinding(bind: key).wireWeight
        }
    }
}
private struct LayoutBinding: Decodable, LayoutObject {
    let bind: String
    init(bind: String) { self.bind = bind }
    init(from decoder: Decoder) throws {
        var object = try LayoutReader(decoder)
        bind = try object.need("bind")
        try object.finish()
    }
    var members: LayoutMembers { [("bind", bind)] }
    func encode(to encoder: Encoder) throws { try encodeMembers(to: encoder) }
}

/// One number for every edge, or top, leading, bottom, trailing.
public enum LayoutPadding: Codable, Sendable, LayoutWire {
    case all(Double)
    case edges([Double])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Double.self) { self = .all(value) } else { self = .edges(try container.decode([Double].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        switch self {
        case .all(let value): try value.encode(to: encoder)
        case .edges(let values): try values.encode(to: encoder)
        }
    }
    var wireWeight: Int {
        switch self {
        case .all(let value): return value.wireWeight
        case .edges(let values): return values.wireWeight
        }
    }
}

/// A frame maximum: points, or the word "infinity".
public enum LayoutLength: Codable, Sendable, LayoutWire {
    case points(Double)
    case infinity
    static let word = "infinity"
    var points: Double? {
        if case .points(let value) = self { return value } else { return nil }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Double.self) { self = .points(value); return }
        guard try container.decode(String.self) == LayoutLength.word else { throw LayoutReader.mismatch }
        self = .infinity
    }
    public func encode(to encoder: Encoder) throws {
        switch self {
        case .points(let value): try value.encode(to: encoder)
        case .infinity: try LayoutLength.word.encode(to: encoder)
        }
    }
    var wireWeight: Int {
        switch self {
        case .points(let value): return value.wireWeight
        case .infinity: return LayoutLength.word.wireWeight
        }
    }
}

public struct LayoutFrame: Codable, Sendable, LayoutObject {
    public let width: Double?, height: Double?, minWidth: Double?, minHeight: Double?
    public let maxWidth: LayoutLength?, maxHeight: LayoutLength?
    public let alignment: LayoutAnchor?

    public init(from decoder: Decoder) throws {
        var object = try LayoutReader(decoder)
        width = try object.take("width"); height = try object.take("height")
        minWidth = try object.take("minWidth"); minHeight = try object.take("minHeight")
        maxWidth = try object.take("maxWidth"); maxHeight = try object.take("maxHeight")
        alignment = try object.take("alignment")
        try object.finish()
    }
    public func encode(to encoder: Encoder) throws { try encodeMembers(to: encoder) }
    var members: LayoutMembers {
        [("width", width), ("height", height), ("minWidth", minWidth), ("minHeight", minHeight),
         ("maxWidth", maxWidth), ("maxHeight", maxHeight), ("alignment", alignment)]
    }
}

/// One entry of the style table. The members of type `LayoutBindable` may name a value; the others are fixed at start.
public struct LayoutStyle: Codable, Sendable, LayoutObject {
    public let font: LayoutFontName?
    public let size: LayoutBindable<Double>?
    public let weight: LayoutBindable<LayoutFontWeight>?
    public let design: LayoutFontDesign?
    /// The PostScript or family name of a font that the widget extension bundles.
    public let fontFamily: String?
    public let monospacedDigit: Bool?
    public let color: LayoutBindable<LayoutColor>?
    public let lineLimit: Int?
    public let minimumScaleFactor: Double?
    public let alignment: LayoutHorizontalAlignment?
    public let padding: LayoutPadding?
    public let frame: LayoutFrame?
    public let background: LayoutBindable<LayoutColor>?
    public let cornerRadius: LayoutBindable<Double>?
    public let opacity: LayoutBindable<Double>?
    public let tint: LayoutBindable<LayoutColor>?
    public let buttonStyle: LayoutButtonStyle?
    public let contentTransition: LayoutContentTransition?

    public init(from decoder: Decoder) throws {
        var object = try LayoutReader(decoder)
        font = try object.take("font"); size = try object.take("size"); weight = try object.take("weight")
        design = try object.take("design"); fontFamily = try object.take("fontFamily")
        monospacedDigit = try object.take("monospacedDigit"); color = try object.take("color")
        lineLimit = try object.take("lineLimit"); minimumScaleFactor = try object.take("minimumScaleFactor")
        alignment = try object.take("alignment"); padding = try object.take("padding"); frame = try object.take("frame")
        background = try object.take("background"); cornerRadius = try object.take("cornerRadius"); opacity = try object.take("opacity")
        tint = try object.take("tint"); buttonStyle = try object.take("buttonStyle")
        contentTransition = try object.take("contentTransition")
        try object.finish()
    }
    public func encode(to encoder: Encoder) throws { try encodeMembers(to: encoder) }
    var members: LayoutMembers {
        let text: LayoutMembers = [("font", font), ("size", size), ("weight", weight), ("design", design), ("fontFamily", fontFamily),
                                   ("monospacedDigit", monospacedDigit), ("color", color), ("lineLimit", lineLimit),
                                   ("minimumScaleFactor", minimumScaleFactor), ("alignment", alignment)]
        let box: LayoutMembers = [("padding", padding), ("frame", frame), ("background", background), ("cornerRadius", cornerRadius),
                                  ("opacity", opacity), ("tint", tint), ("buttonStyle", buttonStyle), ("contentTransition", contentTransition)]
        return text + box
    }
}

/// What assistive technologies read of a node: a label, a value and a hint, each a literal or bound to a value, or
/// that the node and its subtree are hidden from them.
public struct LayoutAccessibility: Codable, Sendable, Equatable, LayoutObject {
    public let label: LayoutBindable<String>?, value: LayoutBindable<String>?, hint: LayoutBindable<String>?
    public let hidden: Bool?

    public init(from decoder: Decoder) throws {
        var object = try LayoutReader(decoder)
        label = try object.take("label"); value = try object.take("value"); hint = try object.take("hint")
        hidden = try object.take("hidden")
        try object.finish()
    }
    public func encode(to encoder: Encoder) throws { try encodeMembers(to: encoder) }
    var members: LayoutMembers { [("label", label), ("value", value), ("hint", hint), ("hidden", hidden)] }
}

/// Renders a node only when the named value is truthy (`when`, the wire member `if`) or not truthy.
public enum LayoutCondition: Sendable {
    case when(String)
    case unless(String)
    public var key: String {
        switch self {
        case .when(let key), .unless(let key): return key
        }
    }
}

/// A node's own members. `text` holds a literal value, `boundText` the value key of a text node with `bind`.
public indirect enum LayoutContent: Sendable {
    case vstack(children: [LayoutNode], spacing: Double?, alignment: LayoutHorizontalAlignment?)
    case hstack(children: [LayoutNode], spacing: Double?, alignment: LayoutVerticalAlignment?)
    case zstack(children: [LayoutNode], alignment: LayoutAnchor?)
    case spacer(minLength: Double?)
    case divider
    case text(String)
    case boundText(String)
    case symbol(name: String, rendering: LayoutSymbolRendering?, variableBind: String?)
    case image(source: LayoutImageSource, resizable: Bool?, contentMode: LayoutContentMode?)
    case path(d: String, box: [Double], stroke: Double?)
    case progress(bind: String, kind: LayoutMeterKind?)
    case gauge(bind: String, min: Double?, max: Double?, kind: LayoutMeterKind?)
    case timerText(start: String, end: String, countsDown: Bool?)
    case button(actionId: String, child: LayoutNode)
    /// A tap on `child` opens the app with `url`: a URL, or bound to a text value that is one.
    case link(url: LayoutBindable<String>, child: LayoutNode)
    /// A switch that shows the flag `bind` beside `child`; its tap is an action with the state asked for.
    case toggle(actionId: String, bind: String, child: LayoutNode)
    /// A view the app registers under `name` in its widget extension. Each prop is a literal or bound to a value.
    case custom(name: String, props: [String: LayoutBindable<LayoutValue>]?)
    /// A node of a type that this version does not know, in an activity that a later crate or server made: it is drawn
    /// as nothing, and only its type is kept. A request never has one.
    case unknown(type: String)
}

private enum LayoutNodeType: String {
    case vstack, hstack, zstack, spacer, divider, text, symbol, image, path, progress, gauge, timerText, button, link, toggle, custom
}

/// Where an image comes from: the asset catalog of the widget extension (`{"asset": name}`), or a PNG that the app
/// wrote into the App Group container (`{"file": name}`).
public enum LayoutImageSource: Codable, Sendable, Equatable, LayoutObject {
    case asset(String)
    case file(String)

    public init(from decoder: Decoder) throws {
        var object = try LayoutReader(decoder)
        let asset: String? = try object.take("asset"), file: String? = try object.take("file")
        switch (asset, file) {
        case let (asset?, nil): self = .asset(asset)
        case let (nil, file?): self = .file(file)
        default: throw LayoutReader.mismatch
        }
        try object.finish()
    }
    public func encode(to encoder: Encoder) throws { try encodeMembers(to: encoder) }
    /// The asset name or the file name.
    public var name: String {
        switch self {
        case .asset(let name), .file(let name): return name
        }
    }
    var members: LayoutMembers {
        switch self {
        case .asset(let name): return [("asset", name)]
        case .file(let name): return [("file", name)]
        }
    }
}

/// One node of a layout tree.
public struct LayoutNode: Codable, Sendable, LayoutObject {
    public let style: String?
    public let condition: LayoutCondition?
    /// `true`: rendered only while the content is stale; `false`: only while it is not. The wire member `ifStale`.
    public let ifStale: Bool?
    /// `true`: rendered only while the Lock Screen presentation fills the screen, in StandBy; `false`: only while it
    /// does not. The wire member `ifFullscreen`.
    public let ifFullscreen: Bool?
    public let accessibility: LayoutAccessibility?
    public let transition: LayoutTransition?
    public let privacy: LayoutPrivacy?
    public let content: LayoutContent
    init(style: String? = nil, condition: LayoutCondition? = nil, accessibility: LayoutAccessibility? = nil, privacy: LayoutPrivacy? = nil,
         content: LayoutContent) {
        self.style = style; self.condition = condition; self.accessibility = accessibility; self.privacy = privacy; self.content = content
        ifStale = nil; ifFullscreen = nil; transition = nil
    }

    public init(from decoder: Decoder) throws {
        var object = try LayoutReader(decoder)
        let name: String = try object.need("type")
        // A node of a later version is read for its type alone: its other members may have shapes this one does not know.
        guard let type = LayoutNodeType(rawValue: name) else {
            guard !object.isStrict else { throw LayoutReader.mismatch }
            (style, condition, ifStale, ifFullscreen, accessibility, transition, privacy) = (nil, nil, nil, nil, nil, nil, nil)
            content = .unknown(type: name)
            return
        }
        style = try object.take("style")
        let when: String? = try object.take("if"), unless: String? = try object.take("unless")
        guard when == nil || unless == nil else { throw LayoutReader.mismatch }
        condition = when.map(LayoutCondition.when) ?? unless.map(LayoutCondition.unless)
        ifStale = try object.take("ifStale"); ifFullscreen = try object.take("ifFullscreen")
        accessibility = try object.take("accessibility"); transition = try object.take("transition"); privacy = try object.take("privacy")
        switch type {
        case .vstack: content = .vstack(children: try object.need("children"), spacing: try object.take("spacing"), alignment: try object.take("alignment"))
        case .hstack: content = .hstack(children: try object.need("children"), spacing: try object.take("spacing"), alignment: try object.take("alignment"))
        case .zstack: content = .zstack(children: try object.need("children"), alignment: try object.take("alignment"))
        case .spacer: content = .spacer(minLength: try object.take("minLength"))
        case .divider: content = .divider
        case .text:
            let value: String? = try object.take("value"), bind: String? = try object.take("bind")
            switch (value, bind) {
            case let (value?, nil): content = .text(value)
            case let (nil, bind?): content = .boundText(bind)
            default: throw LayoutReader.mismatch
            }
        case .symbol: content = .symbol(name: try object.need("name"), rendering: try object.take("rendering"), variableBind: try object.take("variableBind"))
        case .image:
            content = .image(source: try object.need("source"), resizable: try object.take("resizable"), contentMode: try object.take("contentMode"))
        case .path: content = .path(d: try object.need("d"), box: try object.need("box"), stroke: try object.take("stroke"))
        case .progress: content = .progress(bind: try object.need("bind"), kind: try object.take("kind"))
        case .gauge: content = .gauge(bind: try object.need("bind"), min: try object.take("min"), max: try object.take("max"), kind: try object.take("kind"))
        case .timerText: content = .timerText(start: try object.need("start"), end: try object.need("end"), countsDown: try object.take("countsDown"))
        case .button: content = .button(actionId: try object.need("actionId"), child: try object.need("child"))
        case .link: content = .link(url: try object.need("url"), child: try object.need("child"))
        case .toggle: content = .toggle(actionId: try object.need("actionId"), bind: try object.need("bind"), child: try object.need("child"))
        case .custom: content = .custom(name: try object.need("name"), props: try object.take("props"))
        }
        try object.finish()
    }
    public func encode(to encoder: Encoder) throws { try encodeMembers(to: encoder) }

    var members: LayoutMembers {
        var when: String?, unless: String?
        switch condition {
        case .when(let key)?: when = key
        case .unless(let key)?: unless = key
        case nil: break
        }
        let (type, own) = contentMembers
        let common: LayoutMembers = [("type", type), ("style", style), ("if", when), ("unless", unless), ("ifStale", ifStale), ("ifFullscreen", ifFullscreen),
                                     ("accessibility", accessibility), ("transition", transition), ("privacy", privacy)]
        return common + own
    }
    private var contentMembers: (type: String, own: LayoutMembers) {
        switch content {
        case let .vstack(children, spacing, alignment): return ("vstack", [("children", children), ("spacing", spacing), ("alignment", alignment)])
        case let .hstack(children, spacing, alignment): return ("hstack", [("children", children), ("spacing", spacing), ("alignment", alignment)])
        case let .zstack(children, alignment): return ("zstack", [("children", children), ("alignment", alignment)])
        case .spacer(let minLength): return ("spacer", [("minLength", minLength)])
        case .divider: return ("divider", [])
        case .text(let value): return ("text", [("value", value)])
        case .boundText(let bind): return ("text", [("bind", bind)])
        case let .symbol(name, rendering, variableBind): return ("symbol", [("name", name), ("rendering", rendering), ("variableBind", variableBind)])
        case let .image(source, resizable, contentMode):
            return ("image", [("source", source), ("resizable", resizable), ("contentMode", contentMode)])
        case let .path(d, box, stroke): return ("path", [("d", d), ("box", box), ("stroke", stroke)])
        case let .progress(bind, kind): return ("progress", [("bind", bind), ("kind", kind)])
        case let .gauge(bind, min, max, kind): return ("gauge", [("bind", bind), ("min", min), ("max", max), ("kind", kind)])
        case let .timerText(start, end, countsDown): return ("timerText", [("start", start), ("end", end), ("countsDown", countsDown)])
        case let .button(actionId, child): return ("button", [("actionId", actionId), ("child", child)])
        case let .link(url, child): return ("link", [("url", url), ("child", child)])
        case let .toggle(actionId, bind, child): return ("toggle", [("actionId", actionId), ("bind", bind), ("child", child)])
        case let .custom(name, props): return ("custom", [("name", name), ("props", props)])
        case .unknown(let type): return (type, [])
        }
    }
}

/// The priority of each expanded region the layout has, 0 to 100: a higher one gets the width first.
public struct LayoutRegionPriorities: Codable, Sendable, LayoutObject {
    public let leading: Double?, trailing: Double?, center: Double?, bottom: Double?
    public init(from decoder: Decoder) throws {
        var object = try LayoutReader(decoder)
        leading = try object.take("leading"); trailing = try object.take("trailing")
        center = try object.take("center"); bottom = try object.take("bottom")
        try object.finish()
    }
    public func encode(to encoder: Encoder) throws { try encodeMembers(to: encoder) }
    var members: LayoutMembers { [("leading", leading), ("trailing", trailing), ("center", center), ("bottom", bottom)] }
    public subscript(region: LayoutExpandedRegionName) -> Double? {
        switch region {
        case .leading: return leading
        case .trailing: return trailing
        case .center: return center
        case .bottom: return bottom
        }
    }
}

/// The expanded Dynamic Island: at least one region, and the options of its regions.
public struct LayoutExpandedIsland: Codable, Sendable, LayoutObject {
    public let leading: LayoutNode?, trailing: LayoutNode?, center: LayoutNode?, bottom: LayoutNode?
    public let priority: LayoutRegionPriorities?
    /// The regions beside the camera that go below it when they are too wide.
    public let belowIfTooWide: [LayoutExpandedRegionName]?
    public init(from decoder: Decoder) throws {
        var object = try LayoutReader(decoder)
        leading = try object.take("leading"); trailing = try object.take("trailing")
        center = try object.take("center"); bottom = try object.take("bottom")
        priority = try object.take("priority"); belowIfTooWide = try object.take("belowIfTooWide")
        try object.finish()
    }
    public func encode(to encoder: Encoder) throws { try encodeMembers(to: encoder) }
    var members: LayoutMembers {
        [("leading", leading), ("trailing", trailing), ("center", center), ("bottom", bottom), ("priority", priority), ("belowIfTooWide", belowIfTooWide)]
    }
    public subscript(region: LayoutExpandedRegionName) -> LayoutNode? {
        switch region {
        case .leading: return leading
        case .trailing: return trailing
        case .center: return center
        case .bottom: return bottom
        }
    }
}

/// The margins between each presentation of the Dynamic Island and what it shows, as a style's padding.
public struct LayoutIslandMargins: Codable, Sendable, LayoutObject {
    public let expanded: LayoutPadding?, compactLeading: LayoutPadding?, compactTrailing: LayoutPadding?, minimal: LayoutPadding?
    public init(from decoder: Decoder) throws {
        var object = try LayoutReader(decoder)
        expanded = try object.take("expanded"); compactLeading = try object.take("compactLeading")
        compactTrailing = try object.take("compactTrailing"); minimal = try object.take("minimal")
        try object.finish()
    }
    public func encode(to encoder: Encoder) throws { try encodeMembers(to: encoder) }
    var members: LayoutMembers {
        [("expanded", expanded), ("compactLeading", compactLeading), ("compactTrailing", compactTrailing), ("minimal", minimal)]
    }
}

/// The Dynamic Island: at least one part, and the margins of its presentations, which are no part.
public struct LayoutIsland: Codable, Sendable, LayoutObject {
    public let expanded: LayoutExpandedIsland?
    public let compactLeading: LayoutNode?, compactTrailing: LayoutNode?, minimal: LayoutNode?
    public let margins: LayoutIslandMargins?
    public init(from decoder: Decoder) throws {
        var object = try LayoutReader(decoder)
        expanded = try object.take("expanded"); compactLeading = try object.take("compactLeading")
        compactTrailing = try object.take("compactTrailing"); minimal = try object.take("minimal")
        margins = try object.take("margins")
        try object.finish()
    }
    public func encode(to encoder: Encoder) throws { try encodeMembers(to: encoder) }
    var members: LayoutMembers {
        [("expanded", expanded), ("compactLeading", compactLeading), ("compactTrailing", compactTrailing), ("minimal", minimal), ("margins", margins)]
    }
}

/// The wire member `layout`: one tree per region, the two tints and the URL a tap on the activity opens.
public struct LayoutRegions: Codable, Sendable, LayoutObject {
    public let lockScreen: LayoutNode
    public let island: LayoutIsland?
    public let background: LayoutBindable<LayoutColor>?, keyline: LayoutBindable<LayoutColor>?
    /// A URL, or bound to a text value that is one.
    public let url: LayoutBindable<String>?
    /// The tree for the small activity family, on Apple Watch and in CarPlay.
    public let small: LayoutNode?
    public init(from decoder: Decoder) throws {
        var object = try LayoutReader(decoder)
        lockScreen = try object.need("lockScreen"); island = try object.take("island")
        background = try object.take("background"); keyline = try object.take("keyline"); url = try object.take("url")
        small = try object.take("small")
        try object.finish()
    }
    public func encode(to encoder: Encoder) throws { try encodeMembers(to: encoder) }
    var members: LayoutMembers {
        [("lockScreen", lockScreen), ("island", island), ("background", background), ("keyline", keyline), ("url", url), ("small", small)]
    }
}

/// What an activity keeps for its whole life: the layout and the style table.
public struct LayoutDocument: Codable, Sendable {
    public let layout: LayoutRegions
    public let styles: [String: LayoutStyle]?
    init(layout: LayoutRegions, styles: [String: LayoutStyle]?) { self.layout = layout; self.styles = styles }
    public init(from decoder: Decoder) throws {
        var object = try LayoutReader(decoder)
        layout = try object.need("layout"); styles = try object.take("styles")
        try object.finish()
    }
    /// Payload weight of the layout plus the style table (an absent table weighs as `{}`).
    public var weight: Int { layout.wireWeight + (styles?.wireWeight ?? 2) }
    /// Whether two documents are the same layout: their encodings with sorted keys are equal.
    static func same(_ one: LayoutDocument?, _ other: LayoutDocument?) -> Bool {
        switch (one, other) {
        case (nil, nil): return true
        case let (one?, other?):
            // Most comparisons are of the same content; a different weight settles the rest without encoding.
            guard one.weight == other.weight else { return false }
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            guard let first = try? encoder.encode(one), let second = try? encoder.encode(other) else { return false }
            return first == second
        default: return false
        }
    }
}
