import Foundation

extension LifecycleTests {
    /// A content state that carries a layout, as a replace writes it: the layout and the styles beside the values.
    static let replacedState = #"""
    {"revision":4,"values":{"eta":"5 min"},"layout":{"lockScreen":{"type":"text","bind":"eta","style":"big"}},
    "styles":{"big":{"size":40}}}
    """#

    // AK-REPLACE-1, AK-REPLACE-2
    @MainActor static func testLayoutReplace() throws {
        try testStateCarriesALayout()
        try testStateComparesItsLayout()
        try testWidgetChoosesTheLayout()
    }

    /// The layout and the styles of a content state are read and written as top-level members, as a start has them.
    @MainActor private static func testStateCarriesALayout() throws {
        let state = try JSONDecoder().decode(LayoutSnapshot.self, from: Data(replacedState.utf8))
        expect(state.revision == 4 && state.values["eta"] == .string("5 min"), "a replaced state keeps its values")
        expect(state.document?.styles?["big"] != nil, "a replaced state carries the layout and its styles")
        let encoded = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(state)) as? [String: Any]
        expect(encoded?["layout"] != nil && encoded?["styles"] != nil && encoded?["document"] == nil,
               "the layout and the styles are written beside the values, not in a member of their own")
        let readBack = try JSONDecoder().decode(LayoutSnapshot.self, from: try JSONEncoder().encode(state))
        expect(readBack == state, "a replaced state reads back as itself")
        let plain = LayoutSnapshot(revision: 1, values: [:])
        let plainKeys = (try JSONSerialization.jsonObject(with: try JSONEncoder().encode(plain)) as? [String: Any])?.keys.sorted()
        expect(plainKeys == ["revision", "values"], "a state without a layout is written as before")
        expect((try? JSONDecoder.layoutRequests().decode(LayoutSnapshot.self, from: Data(replacedState.utf8))) == nil,
               "the snapshot of a request carries no layout: a replace gives it beside the snapshot")
        let stylesAlone = #"{"revision":1,"values":{},"styles":{"big":{"size":40}}}"#
        expect((try? JSONDecoder.layoutRequests().decode(LayoutSnapshot.self, from: Data(stylesAlone.utf8))) == nil,
               "nor styles alone")
        expect((try? JSONDecoder().decode(LayoutSnapshot.self, from: Data(stylesAlone.utf8)))?.document == nil,
               "a widget reads styles without a layout as no layout")
    }

    /// Two states that differ only in their layout are different content: ActivityKit and the lifecycle must not take a
    /// replace for a repeat.
    @MainActor private static func testStateComparesItsLayout() throws {
        let replaced = try JSONDecoder().decode(LayoutSnapshot.self, from: Data(replacedState.utf8))
        let other = try JSONDecoder().decode(LayoutSnapshot.self, from: Data(replacedState.replacingOccurrences(of: "40", with: "41").utf8))
        let without = LayoutSnapshot(revision: 4, values: ["eta": .string("5 min")])
        expect(replaced != without && without != replaced, "a state with a layout differs from the same values without one")
        expect(replaced != other, "states with different layouts differ")
        expect(replaced.content != without.content, "the content without its timestamp keeps the layout")
        let again = try JSONDecoder().decode(LayoutSnapshot.self, from: Data(replacedState.utf8))
        expect(again == replaced && again.hashValue == replaced.hashValue, "the same layout is the same state")
        expect(LayoutActivity.sameContent(replaced, again) && !LayoutActivity.sameContent(replaced, without),
               "the lifecycle tells a replace from a repeat")
    }

    /// The widget draws the layout of the state where it has one, and the start's where it has none.
    @MainActor private static func testWidgetChoosesTheLayout() throws {
        let attributes = #"{"instanceID":"i","activityKey":"k","schemaVersion":2,"fallback":"none","initialFingerprint":"f","#
            + #""document":{"layout":{"lockScreen":{"type":"text","value":"Start"}}}}"#
        let start = try JSONDecoder().decode(LiveActivityLayoutAttributes.self, from: Data(attributes.utf8))
        let replaced = try JSONDecoder().decode(LayoutSnapshot.self, from: Data(replacedState.utf8))
        expect(start.document(for: replaced).styles?["big"] != nil, "a state with a layout is drawn with it")
        expect(start.document(for: LayoutSnapshot(revision: 5, values: [:])).styles == nil,
               "a state without one is drawn with the start's layout")
    }
}

extension LifecycleTests {
    /// An update request that replaces the meter's layout with one that shows `eta`.
    static func replaceRequest(_ id: String, revision: Int64, eta: String = "5 min") throws -> LayoutUpdateRequest {
        let json = #"{"id":"\#(id)","snapshot":{"revision":\#(revision),"values":{"eta":"\#(eta)"}},"#
            + #""layout":{"lockScreen":{"type":"text","bind":"eta","style":"big"}},"styles":{"big":{"size":40}}}"#
        return try JSONDecoder.layoutRequests().decode(LayoutUpdateRequest.self, from: Data(json.utf8))
    }

    // AK-REPLACE-3, AK-REPLACE-4
    @MainActor static func testLayoutReplaceLifecycle() async throws {
        let backend = FakeLayoutBackend()
        let controller = LayoutActivityController(backend: backend)
        let started = try await controller.start(meterRequest())
        let replace = try replaceRequest(started.id, revision: 1)
        expect(replace.document?.styles?["big"] != nil, "an update request reads the layout and the styles beside its snapshot")
        let replaced = try await controller.update(replace)
        expect(replaced.snapshot.values == ["eta": .string("5 min")], "a replace takes values of other keys")
        expect(backend.activities[0].snapshot.document?.styles?["big"] != nil, "ActivityKit gets the layout in the content state")
        let record = try JSONSerialization.jsonObject(with: JSONEncoder().encode(replaced)) as? [String: Any]
        let recorded = (record?["snapshot"] as? [String: Any])?.keys.sorted()
        expect(recorded == ["revision", "values"], "the record that Rust reads carries no layout")
        let later = try await controller.update(layoutUpdate(started.id, LayoutSnapshot(revision: 2, values: ["eta": .string("4 min")])))
        expect(later.snapshot.revision == 2 && backend.activities[0].snapshot.document?.styles?["big"] != nil,
               "a later update keeps the replaced layout in the content state")
        await expectError("INVALID_INPUT") { _ = try await controller.update(layoutUpdate(started.id, meter(3))) }
        let updates = backend.updates
        _ = try await controller.update(layoutUpdate(started.id, LayoutSnapshot(revision: 2, values: ["eta": .string("4 min")])))
        expect(backend.updates == updates, "the same content again is a repeat, the layout included")
        let again = try await controller.update(try replaceRequest(started.id, revision: 2, eta: "4 min"))
        expect(again.snapshot.revision == 2 && backend.updates == updates, "the replace that the layout already shows is a repeat too")
        // The content of a start has no layout of its own: a replace at the revision a start shows is other content,
        // even with the start's own layout and values.
        let fresh = try await controller.start(meterRequest("job:same"))
        let ownLayout = #"{"id":"\#(fresh.id)","snapshot":{"revision":0,"values":{"title":"Download","progress":0}},"#
            + #""layout":{"lockScreen":\#(meterLayout)}}"#
        await expectError("CONFLICT") {
            _ = try await controller.update(try JSONDecoder.layoutRequests().decode(LayoutUpdateRequest.self, from: Data(ownLayout.utf8)))
        }
        await expectError("CONFLICT") { _ = try await controller.update(try replaceRequest(started.id, revision: 2, eta: "3 min")) }
        var end = LayoutEndRequest(id: started.id, policy: EndPolicy(kind: "immediate", at: nil),
                                   snapshot: LayoutSnapshot(revision: 3, values: ["eta": .string("done")]))
        _ = try await controller.end(end)
        expect(backend.ended.last?.document?.styles?["big"] != nil, "an end with content keeps the replaced layout")
        end = LayoutEndRequest(id: started.id, policy: EndPolicy(kind: "immediate", at: nil))
        _ = try await controller.end(end)

        let other = try await controller.start(meterRequest("job:2"))
        let broken = #"{"id":"\#(other.id)","snapshot":{"revision":1,"values":{"eta":"x"}},"layout":{"lockScreen":{"type":"text","bind":"missing"}}}"#
        await expectError("INVALID_INPUT") {
            _ = try await controller.update(try JSONDecoder.layoutRequests().decode(LayoutUpdateRequest.self, from: Data(broken.utf8)))
        }
        let stylesAlone = #"{"id":"\#(other.id)","snapshot":{"revision":1,"values":{"title":"x","progress":0}},"styles":{"big":{"size":40}}}"#
        expect((try? JSONDecoder.layoutRequests().decode(LayoutUpdateRequest.self, from: Data(stylesAlone.utf8))) == nil,
               "an update with styles but no layout is refused")
        let heavy = String(repeating: "x", count: 1000)
        let tooHeavy = #"{"id":"\#(other.id)","snapshot":{"revision":1,"values":{"eta":"\#(heavy)","a":"\#(heavy)","b":"\#(heavy)","c":"\#(heavy)"}},"#
            + #""layout":{"lockScreen":{"type":"text","bind":"eta"}}}"#
        await expectError("PAYLOAD_TOO_LARGE") {
            _ = try await controller.update(try JSONDecoder.layoutRequests().decode(LayoutUpdateRequest.self, from: Data(tooHeavy.utf8)))
        }
    }
}

extension LifecycleTests {
    /// The meter's keys under another layout: a replace that keeps the keys.
    static func sameKeysReplace(_ id: String, revision: Int64) throws -> LayoutUpdateRequest {
        let json = #"{"id":"\#(id)","snapshot":{"revision":\#(revision),"values":{"title":"Replaced","progress":0.5}},"#
            + #""layout":{"lockScreen":{"type":"hstack","children":[{"type":"text","bind":"title"},{"type":"progress","bind":"progress"}]}}}"#
        return try JSONDecoder.layoutRequests().decode(LayoutUpdateRequest.self, from: Data(json.utf8))
    }

    // AK-REPLACE-4, AK-REPLACE-7
    @MainActor static func testLayoutReplaceEdges() async throws {
        // ActivityKit's list can lag behind the process's own updates; the replaced layout still goes into later content.
        for mode in [ReceiptMode.full, .redacted] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("replace-\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: url) }
            let backend = FakeLayoutBackend()
            backend.delayObservation = true
            let controller = LayoutActivityController(backend: backend, store: FileReceiptStore(url: url, mode: mode))
            let started = try await controller.start(meterRequest())
            _ = try await controller.update(try sameKeysReplace(started.id, revision: 1))
            _ = try await controller.update(layoutUpdate(started.id, meter(2, 0.7, title: "Later")))
            expect(backend.sent.last?.revision == 2 && backend.sent.last?.document != nil,
                   "a lagging list does not lose the replaced layout (\(mode))")
        }

        let backend = FakeLayoutBackend()
        let controller = LayoutActivityController(backend: backend)
        let started = try await controller.start(meterRequest())
        _ = try await controller.update(try replaceRequest(started.id, revision: 1))
        let listed = try await controller.list()
        let keys = (try JSONSerialization.jsonObject(with: JSONEncoder().encode(listed)) as? [[String: Any]])?
            .compactMap { ($0["snapshot"] as? [String: Any])?.keys.sorted() }
        expect(keys == [["revision", "values"]], "the list that Rust reads carries no layout")
        _ = try await controller.end(LayoutEndRequest(id: started.id, policy: EndPolicy(kind: "default", at: nil)))
        expect(backend.ended.last?.document?.styles?["big"] != nil, "an end without content keeps the replaced layout")

        // ActivityKit counts an update's content state alone against its 4 KB, whatever the attributes hold
        // (measured on iOS 26.3, 18.0 and 16.2): a replace after a large start fits while its own content does.
        // A stack of `count` texts of 200 copies of `piece` each (200 code points is a literal's most).
        func stack(_ piece: String, _ count: Int) -> String {
            let text = #"{"type":"text","value":"\#(String(repeating: piece, count: 200))"}"#
            return #"{"type":"vstack","children":[\#(Array(repeating: text, count: count).joined(separator: ","))]}"#
        }
        let big = try await controller.start(layoutRequest(layoutJSON(key: "big", lockScreen: stack("w", 12), values: #"{"title":"x"}"#)))
        let roomy = #"{"id":"\#(big.id)","snapshot":{"revision":1,"values":{"eta":"1"}},"layout":{"lockScreen":\#(stack("n", 10))}}"#
        _ = try await controller.update(try JSONDecoder.layoutRequests().decode(LayoutUpdateRequest.self, from: Data(roomy.utf8)))
        expect(backend.sent.last?.document != nil, "a replace whose content fits is sent beside a large start")
        let escaped = #"{"id":"\#(big.id)","snapshot":{"revision":2,"values":{"eta":"1"}},"layout":{"lockScreen":\#(stack("\\\"", 10))}}"#
        await expectError("PAYLOAD_TOO_LARGE") {
            _ = try await controller.update(try JSONDecoder.layoutRequests().decode(LayoutUpdateRequest.self, from: Data(escaped.utf8)))
        }

        // Between the check's 3900 bytes and the 4 KB that ActivityKit takes on iOS 26.3: iOS 18.0 dropped 4007.
        let quoted = String(repeating: "\\\"", count: 490)
        let near = #"{"id":"\#(big.id)","snapshot":{"revision":2,"values":{"a":"\#(quoted)","b":"\#(quoted)","c":"\#(quoted)","d":"\#(quoted)"}},"#
            + #""layout":{"lockScreen":{"type":"text","bind":"a"}}}"#
        let nearRequest = try JSONDecoder.layoutRequests().decode(LayoutUpdateRequest.self, from: Data(near.utf8))
        let nearBytes = try JSONEncoder().encode(nearRequest.snapshot.with(document: nearRequest.document)).count
        expect(nearBytes > 3900 && nearBytes <= 4096, "the case lies between the two limits: \(nearBytes) bytes")
        await expectError("PAYLOAD_TOO_LARGE") { _ = try await controller.update(nearRequest) }

        let request = try replaceRequest("la-1", revision: 3)
        let again = try JSONDecoder.layoutRequests().decode(LayoutUpdateRequest.self, from: try JSONEncoder().encode(request))
        expect(again.snapshot == request.snapshot && LayoutDocument.same(again.document, request.document),
               "an update request with a layout reads back as itself")
    }
}
