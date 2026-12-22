import XCTest
import CellBase
import SwiftUI
@testable import Binding
#if os(macOS)
import AppKit
#endif

@MainActor
final class EditorHelperParityTests: XCTestCase {
    private enum Scene: String, CaseIterable { case empty = "tom", proposal = "forslag", issues = "sjekkfunn", offline = "uten-modell" }
    private let model = "Modell: Mistral Small (Mistral, EU) · studentkvoten din · Bytt"
    private let summary = "Forslag (1 endring): radmalen blir en VStack med sted og status under hverandre. Forhåndsvist i siden, ikke brukt ennå."
    private var calls: [(String, Object)] = []
    private var scene = Scene.empty
    private var accepted = false
    private var wrongDocument = false
    private var deny = false
    private var documentID = "fixture"

    private func configuration(_ accepted: Bool) -> CellConfiguration {
        var page = CellConfiguration(name: "Intervjuer")
        page.uuid = "wp5"
        let fields: [SkeletonElement] = [.Text(SkeletonText(keypath: "sted")), .Text(SkeletonText(keypath: "status"))]
        let row = SkeletonVStack(elements: accepted ? fields : [.HStack(SkeletonHStack(elements: fields))])
        let list = SkeletonList(elements: [
            .object(["sted": .string("Oslo"), "status": .string("transkribert")]),
            .object(["sted": .string("Bergen"), "status": .string("transkribert")]),
            .object(["sted": .string("Tromsø"), "status": .string("ikke startet")])
        ], flowElementSkeleton: row)
        page.skeleton = .VStack(SkeletonVStack(elements: [
            .Text(SkeletonText(text: "Intervjuer")), .List(list)
        ]))
        return page
    }

    private func sorted<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    private func assertPayload(_ actual: Object, _ expected: Object, line: UInt = #line) throws {
        XCTAssertEqual(try sorted(ValueType.object(actual)), try sorted(ValueType.object(expected)), line: line)
    }

    private func projection(_ scene: Scene) throws -> Object {
        let offline = scene == .offline
        var helper: Object = [
            "modelLine": offline ? .null : .string(model), "noModel": .bool(offline),
            "scriptID": .string("choose-language-model-v1"),
            "disclosure": .string("Hjelperen får utkastet til denne siden, valgt element og hva cellen siden bruker kan gjøre. Ingenting sendes før du spør."),
            "conversation": .list([]), "proposal": .null
        ]
        var result: Object = ["documentID": .string(wrongDocument ? "other" : documentID),
                              "json": .string(try sorted(configuration(accepted))), "selectionKind": .string("list")]
        let finding = "Radmalen må være en VStack for å vise sted og status under hverandre."
        if offline {
            helper["findings"] = .list([.string(finding)])
            helper["elementNames"] = .list(["VStack", "HStack", "Text", "List", "Button", "TextField",
                                             "TextArea", "Toggle", "Image", "Picker", "Spacer", "Divider"].map(ValueType.string))
        } else if scene != .empty {
            helper["conversation"] = .list([.object([
                "question": .string("Lag forslag"), "kind": .string("proposal"), "text": .string(summary),
                "model": .string("Mistral Small"), "provider": .string("Mistral"), "sources": .list([])
            ])])
            helper["proposal"] = .object([
                "summary": .string(summary), "id": .string("p1"), "checkClean": .bool(scene == .proposal),
                "findings": .list(scene == .issues ? [.string(finding)] : []),
                "unknownKeypaths": .list([]), "uncheckedEndpoints": .list([]),
                "diff": .object(["removed": .list([.string("\"flowElementSkeleton\": { \"HStack\": …")]),
                                 "added": .list([.string("\"flowElementSkeleton\": { \"VStack\": …")])])
            ])
            result["preview"] = .object(["kind": .string("proposal"), "json": .string(try sorted(configuration(true)))])
        }
        result["helper"] = .object(helper)
        return result
    }

    private func bridge() -> EditorHelperBridge {
        EditorHelperBridge { [self] key, payload in
            calls.append((key, payload ?? [:]))
            switch key {
            case "editor.open": documentID = try XCTUnwrap(BindingChatValue.string(payload?["documentID"]))
            case "editor.select", "editor.close", "chatHub.onboarding.start": break
            case "chatHub.state":
                return .object(["onboarding": .object(["script": .object(["scriptID": .string("choose-language-model-v1")])])])
            case "editor.state": return .object(try projection(scene))
            case "editor.helper.ask": scene = .proposal
            case "editor.helper.adjust": scene = .issues
            case "editor.helper.reject": scene = .empty
            case "editor.helper.accept":
                if deny { return .object(["ok": .bool(false), "message": .string("Ikke tilgang")]) }
                accepted = true
                scene = .empty
            default: XCTFail("Unexpected action \(key)")
            }
            return .object(["ok": .bool(true)])
        }
    }

    private func start(canEdit: Bool = true) async -> (EditorState, EditorHelperSession) {
        let editor = EditorState()
        editor.beginEditing(configuration: configuration(false), sourceBackedContext: EditorSourceBackedContext(
            canEdit: canEdit, sourceCellEndpoint: "cell:///Example", sourceCellName: "Example", accessSummary: "fixture"))
        editor.selectNode(SkeletonNodePath(indices: [1]))
        let session = EditorHelperSession()
        await session.load(editor) { self.bridge() }
        return (editor, session)
    }

    func testAskPreviewAdjustRejectAcceptAndUndo() async throws {
        let (editor, session) = await start()
        XCTAssertNil(session.error)
        let id = ValueType.string(documentID)
        try assertPayload(try XCTUnwrap(calls.first { $0.0 == "editor.select" }).1, ["path": .string("root.1"), "documentID": id])
        await session.perform(.ask("Lag forslag"), in: editor)
        try assertPayload(try XCTUnwrap(calls.first { $0.0 == "editor.helper.ask" }).1,
                          ["question": .string("Lag forslag"), "modelLine": .string(model),
                           "selectionPath": .string("root.1"), "documentID": id])
        XCTAssertEqual(try sorted(session.preview(in: editor)), try sorted(configuration(true).skeleton))
        XCTAssertFalse(editor.canUndo)
        await session.perform(.adjust("Vis status", "p1"), in: editor)
        try assertPayload(try XCTUnwrap(calls.first { $0.0 == "editor.helper.adjust" }).1,
                          ["text": .string("Vis status"), "modelLine": .string(model), "proposalID": .string("p1"),
                           "selectionPath": .string("root.1"), "documentID": id])
        XCTAssertEqual(session.state?.helper.proposal?.clean, false)
        await session.perform(.reject("p1"), in: editor)
        XCTAssertNil(session.preview(in: editor))
        XCTAssertFalse(editor.canUndo)
        await session.perform(.ask("Igjen"), in: editor)
        await session.perform(.accept("p1"), in: editor)
        for key in ["editor.helper.reject", "editor.helper.accept"] {
            try assertPayload(try XCTUnwrap(calls.first { $0.0 == key }).1,
                              ["proposalID": .string("p1"), "documentID": id])
        }
        XCTAssertEqual(try sorted(editor.workingConfiguration), try sorted(configuration(true)))
        XCTAssertEqual(editor.currentSourceBackedContext?.sourceCellName, "Example")
        editor.undo()
        XCTAssertFalse(editor.canUndo)
        XCTAssertEqual(try sorted(editor.workingConfiguration), try sorted(configuration(false)))
        XCTAssertNil(session.preview(in: editor))
    }

    func testReaderAndStaleProposalCannotAccept() async {
        scene = .proposal
        let (reader, session) = await start(canEdit: false)
        await session.perform(.accept("p1"), in: reader)
        let (editor, other) = await start()
        await other.perform(.accept("old"), in: editor)
        editor.replaceWorkingCopy(with: .Text(SkeletonText(text: "Endret lokalt")))
        await other.perform(.accept("p1"), in: editor)
        XCTAssertFalse(calls.contains { $0.0 == "editor.helper.accept" })
        XCTAssertNil(other.preview(in: editor))
    }

    func testAgreementDenialAndWrongFocusDoNotMutateDraft() async {
        scene = .proposal
        let (editor, session) = await start()
        deny = true
        await session.perform(.accept("p1"), in: editor)
        XCTAssertEqual(session.error, "Ikke tilgang")
        XCTAssertFalse(editor.canUndo)
        wrongDocument = true
        let (_, another) = await start()
        XCTAssertNil(another.state)
        XCTAssertNotNil(another.error)
    }

    func testChangedSourceCannotBePartiallyAccepted() throws {
        var value = try projection(.proposal)
        var changed = configuration(true)
        changed.discovery = CellConfigurationDiscovery(sourceCellEndpoint: "cell:///Other")
        value["preview"] = .object(["kind": .string("proposal"), "json": .string(try sorted(changed))])
        let state = try JSONDecoder().decode(EditorHelperState.self, from: JSONEncoder().encode(value))
        XCTAssertNil(state.checkedSkeleton())
    }

    func testNoModelOpensButlerAndRefreshes() async throws {
        scene = .offline
        let (editor, session) = await start()
        XCTAssertEqual(session.state?.helper.elementNames?.count, 12)
        await session.perform(.ask("Hei"), in: editor)
        XCTAssertFalse(calls.contains { $0.0 == "editor.helper.ask" })
        _ = try await session.choose("start", payload: ["scriptID": .string(EditorHelperSession.choiceScript)])
        try assertPayload(try XCTUnwrap(calls.first { $0.0 == "chatHub.onboarding.start" }).1,
                          ["scriptID": .string("choose-language-model-v1")])
        scene = .empty
        await session.load(editor) { self.bridge() }
        XCTAssertEqual(session.state?.helper.modelLine, model)
        XCTAssertEqual(calls.filter { $0.0 == "editor.open" }.count, 1)
    }

#if os(macOS)
    func testPanelSnapshots() async throws {
        for width in [380, 360] {
            var images = Set<Data>()
            for example in Scene.allCases {
                let state = try JSONDecoder().decode(EditorHelperState.self, from: JSONEncoder().encode(projection(example)))
                let panel = EditorHelperPanel(state: state, name: "Intervjuer", canEdit: true, busy: false,
                                              send: { _ in false }, choose: { _, _ in [:] }, refresh: {})
                let size = NSSize(width: CGFloat(width), height: width == 380 ? 764 : 420)
                let host = NSHostingView(rootView: panel.frame(width: size.width, height: size.height)
                    .background(Color.white).environment(\.colorScheme, .light))
                host.frame = NSRect(origin: .zero, size: size)
                let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.animationBehavior = .none
                window.contentView = host
                defer { window.close() }
                window.orderFront(nil)
                host.layoutSubtreeIfNeeded()
                host.displayIfNeeded()
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                XCTAssertGreaterThan(data.count, 3000)
                XCTAssertTrue(images.insert(data).inserted)
                let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
                attachment.name = "wp5-\(width)-\(example.rawValue).png"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }
#endif
}
