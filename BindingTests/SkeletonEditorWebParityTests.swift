// SPDX-License-Identifier: Apache-2.0
// SPDX-FileCopyrightText: Copyright (c) 2026 Stiftelsen Digipomps and HAVEN contributors

import XCTest
import CellBase
@testable import Binding

/// HD-0688: the app's skeleton editor must reach every element the web editor reaches, with
/// the same paths, and offer the same tools around the selected element.
///
/// The fixture has the shape of «HAVEN Agent på denne maskinen» in «Utvid entiteten»
/// (`EntityScaffoldExtensionCell.agentCard`): a card VStack with a heading and a List whose row
/// template is a VStack of row kinds; the pairing kind holds a button row.
@MainActor
final class SkeletonEditorWebParityTests: XCTestCase {
    /// Kjetil's acceptance button, verbatim.
    private let pairButtonJSON = #"{"Button":{"keypath":"entityExtension.extension.toolLinks.pairAgent","label":"Par agenten med denne HAVEN-en","payload":true}}"#

    private func agentCard() -> SkeletonElement {
        let pairing = SkeletonElement.VStack(SkeletonVStack(elements: [
            .Text(SkeletonText(keypath: "title")),
            .Text(SkeletonText(keypath: "body")),
            .HStack(SkeletonHStack(elements: [
                .Button(SkeletonButton(keypath: "entityExtension.extension.toolLinks.refresh", label: "Oppdater"))
            ]))
        ], spacing: 8))
        let note = SkeletonElement.VStack(SkeletonVStack(elements: [.Text(SkeletonText(keypath: "text"))]))
        let list = SkeletonElement.List(SkeletonList(
            keypath: "entityExtension.state.toolAgentRows",
            flowElementSkeleton: SkeletonVStack(elements: [pairing, note], spacing: 0)
        ))
        // root.0 = heading, root.1 = List, root.1.0 = row template, root.1.0.0 = pairing kind.
        return .VStack(SkeletonVStack(elements: [
            .Text(SkeletonText(text: "HAVEN Agent på denne maskinen")),
            list
        ], spacing: 8))
    }

    private func encodedWorkingCopy(_ state: EditorState) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(try XCTUnwrap(state.workingCopy))
    }

    private func path(_ indices: Int...) -> SkeletonNodePath { SkeletonNodePath(indices: indices) }

    private func editor(_ skeleton: SkeletonElement) -> EditorState {
        var configuration = CellConfiguration(name: "Utvid entiteten (fixture)")
        configuration.skeleton = skeleton
        let state = EditorState()
        state.beginEditing(configuration: configuration)
        return state
    }

    // Goal 1: every element inside the card can be selected, including inside list rows.

    func testElementsInsideListRowsHaveTheWebPaths() throws {
        let card = agentCard()
        let nodes = SkeletonTreeQueries.linearizedNodes(in: card).map(\.path.description)
        // Same convention as web: List child 0 is the row template (`<list>.0.N`).
        XCTAssertEqual(nodes, ["root", "0", "1", "1.0", "1.0.0", "1.0.0.0", "1.0.0.1", "1.0.0.2", "1.0.0.2.0", "1.0.1", "1.0.1.0"])

        let refresh = try XCTUnwrap(SkeletonTreeQueries.element(in: card, at: path(1, 0, 0, 2, 0)))
        guard case .Button(let button) = refresh else { return XCTFail("Expected the refresh button, got \(refresh)") }
        XCTAssertEqual(button.keypath, "entityExtension.extension.toolLinks.refresh")
    }

    func testSelectingAnElementInsideAListRowIsAccepted() {
        let state = editor(agentCard())
        state.selectNode(path(1, 0, 0, 1))
        XCTAssertEqual(state.selectedNodePath, path(1, 0, 0, 1))
    }

    // Goal 3: Kjetil's button can be put into the card with the editor and is kept.

    func testKjetilsPairButtonCanBeInsertedIntoThePairingRow() throws {
        let button = try JSONDecoder().decode(SkeletonElement.self, from: Data(pairButtonJSON.utf8))
        let state = editor(agentCard())
        state.insertNode(button, into: path(1, 0, 0, 2), at: 0)

        let working = try XCTUnwrap(state.workingCopy)
        let inserted = try XCTUnwrap(SkeletonTreeQueries.element(in: working, at: path(1, 0, 0, 2, 0)))
        guard case .Button(let pair) = inserted else { return XCTFail("Expected the pair button, got \(inserted)") }
        XCTAssertEqual(pair.keypath, "entityExtension.extension.toolLinks.pairAgent")
        XCTAssertEqual(pair.label, "Par agenten med denne HAVEN-en")
        // The List keeps its data source; only the template changed.
        guard case .VStack(let root) = working, case .List(let list) = root.elements[1] else {
            return XCTFail("Card lost its List")
        }
        XCTAssertEqual(list.keypath, "entityExtension.state.toolAgentRows")
        XCTAssertEqual(list.flowElementSkeleton?.elements.count, 2)
    }

    func testTheRowTemplateItselfCannotBeDeletedOrReplacedByANonStack() throws {
        let card = agentCard()
        XCTAssertNil(SkeletonTreeMutations.delete(in: card, at: path(1, 0)))
        XCTAssertNil(SkeletonTreeMutations.replace(.Text(SkeletonText(text: "x")), in: card, at: path(1, 0)))
        let state = editor(card)
        state.selectNode(path(1, 0))
        XCTAssertEqual(state.selectionToolbarCapabilities, .init(canSelectParent: true))
    }

    // Goal 3 through the inspector: the same steps Kjetil takes in the app (palette Button,
    // then label, keypath and payload in the inspector), ending in his exact JSON.

    func testKjetilsPairButtonIsBuiltWithTheInspectorIncludingItsPayload() throws {
        let state = editor(agentCard())
        state.insertNode(SkeletonInsertElementKind.button.makeElement(), into: path(1, 0, 0, 2), at: 0)
        state.selectNode(path(1, 0, 0, 2, 0))
        let selected = try XCTUnwrap(state.selectedElement)

        // The inspector offers payload for a Button, as web does for any scalar field.
        XCTAssertTrue(SkeletonElementParameterCatalog.supportedKeys(for: selected).contains(.payload))
        XCTAssertTrue(SkeletonElementParameterCatalog.addableKeys(for: selected).contains(.payload))

        // «Set» on label and keypath (the inspector's string path), then «Add» payload and «Set» it as bool.
        let selection = try XCTUnwrap(state.selectedNodePath)
        state.updateElement(at: selection) { element in
            XCTAssertTrue(SkeletonElementParameterKey.label.set(string: "Par agenten med denne HAVEN-en", on: &element))
        }
        state.updateElement(at: selection) { element in
            XCTAssertTrue(SkeletonElementParameterKey.keypath.set(string: "entityExtension.extension.toolLinks.pairAgent", on: &element))
        }
        XCTAssertNil(state.applySelectedPayloadDraft("true", as: .bool))

        let built = try XCTUnwrap(state.selectedElement)
        guard case .Button(let pair) = built else { return XCTFail("Expected a Button, got \(built)") }
        XCTAssertEqual(pair.keypath, "entityExtension.extension.toolLinks.pairAgent")
        XCTAssertEqual(pair.label, "Par agenten med denne HAVEN-en")
        guard case .bool(true)? = pair.payload else { return XCTFail("Payload is \(String(describing: pair.payload))") }
        XCTAssertEqual(SkeletonElementParameterKey.payload.textValue(on: built), "true")

        // Same wire value as Kjetil's JSON: compare the decoded fields of both encodings.
        let expected = try JSONSerialization.jsonObject(with: Data(pairButtonJSON.utf8)) as? [String: [String: Any]]
        let actual = try JSONSerialization.jsonObject(with: JSONEncoder().encode(built)) as? [String: [String: Any]]
        let expectedButton = try XCTUnwrap(expected?["Button"])
        let actualButton = try XCTUnwrap(actual?["Button"])
        XCTAssertEqual(actualButton["keypath"] as? String, expectedButton["keypath"] as? String)
        XCTAssertEqual(actualButton["label"] as? String, expectedButton["label"] as? String)
        XCTAssertEqual(actualButton["payload"] as? Bool, true)
    }

    func testPayloadTypesMatchWebAndBadInputChangesNothing() throws {
        let state = editor(agentCard())
        state.selectNode(path(1, 0, 0, 2, 0))
        XCTAssertNil(state.applySelectedPayloadDraft("42", as: .number))
        XCTAssertEqual(SkeletonElementParameterKey.payload.textValue(on: try XCTUnwrap(state.selectedElement)), "42")
        XCTAssertNil(state.applySelectedPayloadDraft("2,5", as: .number))
        XCTAssertEqual(SkeletonElementParameterKey.payload.textValue(on: try XCTUnwrap(state.selectedElement)), "2.5")
        XCTAssertNil(state.applySelectedPayloadDraft("  hei  ", as: .text))
        XCTAssertEqual(SkeletonElementParameterKey.payload.textValue(on: try XCTUnwrap(state.selectedElement)), "hei")
        XCTAssertNil(state.applySelectedPayloadDraft(#"{"agent": "mac", "force": true}"#, as: .json))
        let json = try XCTUnwrap(SkeletonElementParameterKey.payload.textValue(on: try XCTUnwrap(state.selectedElement)))
        XCTAssertTrue(json.contains("\"agent\""), json)
        XCTAssertEqual(SkeletonPayloadEditing.kind(of: SkeletonElementParameterKey.payload.payloadValue(on: try XCTUnwrap(state.selectedElement))), .json)

        let before = try encodedWorkingCopy(state)
        XCTAssertEqual(state.applySelectedPayloadDraft("ja", as: .bool), SkeletonPayloadParseError.notBool.message)
        XCTAssertEqual(state.applySelectedPayloadDraft("tolv", as: .number), SkeletonPayloadParseError.notNumber.message)
        XCTAssertEqual(state.applySelectedPayloadDraft("{nope", as: .json), SkeletonPayloadParseError.invalidJSON.message)
        XCTAssertEqual(try encodedWorkingCopy(state), before)

        // Payload belongs to Button only; a Text has none.
        state.selectNode(path(1, 0, 0, 0))
        XCTAssertNotNil(state.applySelectedPayloadDraft("true", as: .bool))
        XCTAssertFalse(SkeletonElementParameterCatalog.supportedKeys(for: state.selectedElement).contains(.payload))
    }

    func testPayloadIsRemovedWithTheInspectorAndUndoBringsItBack() throws {
        let state = editor(agentCard())
        state.selectNode(path(1, 0, 0, 2, 0))
        XCTAssertNil(state.applySelectedPayloadDraft("true", as: .bool))
        let selection = try XCTUnwrap(state.selectedNodePath)
        state.updateElement(at: selection) { element in
            SkeletonElementParameterKey.payload.clear(on: &element)
        }
        XCTAssertFalse(SkeletonElementParameterKey.payload.isSet(on: try XCTUnwrap(state.selectedElement)))
        state.undo()
        XCTAssertTrue(SkeletonElementParameterKey.payload.isSet(on: try XCTUnwrap(state.selectedElement)))
    }

    // Raw Node: editable JSON for the selected node, validated before anything changes, with undo.

    func testRawNodeCanBeEditedValidatedAndUndone() throws {
        let state = editor(agentCard())
        state.selectNode(path(1, 0, 0, 2, 0))
        let raw = try XCTUnwrap(state.selectedNodeRawJSON)
        XCTAssertTrue(raw.contains("toolLinks.refresh"), raw)

        XCTAssertNil(state.replaceSelectedNode(withRawJSON: pairButtonJSON))
        let replaced = try XCTUnwrap(state.selectedElement)
        guard case .Button(let pair) = replaced else { return XCTFail("Expected a Button, got \(replaced)") }
        XCTAssertEqual(pair.keypath, "entityExtension.extension.toolLinks.pairAgent")
        guard case .bool(true)? = pair.payload else { return XCTFail("Payload lost in raw edit") }
        XCTAssertEqual(state.selectedNodePath, path(1, 0, 0, 2, 0))

        let before = try encodedWorkingCopy(state)
        guard case .invalidJSON? = state.replaceSelectedNode(withRawJSON: "{\"Button\": ") else {
            return XCTFail("Broken JSON must be refused")
        }
        XCTAssertEqual(try encodedWorkingCopy(state), before)

        state.undo()
        guard case .Button(let restored) = try XCTUnwrap(state.selectedElement) else { return XCTFail("Undo lost the node") }
        XCTAssertEqual(restored.keypath, "entityExtension.extension.toolLinks.refresh")
    }

    func testRawNodeCannotTurnTheRowTemplateIntoANonStack() throws {
        let state = editor(agentCard())
        state.selectNode(path(1, 0))
        let before = try encodedWorkingCopy(state)
        XCTAssertEqual(state.replaceSelectedNode(withRawJSON: #"{"Text":{"text":"x"}}"#), .rejectedAtPath)
        XCTAssertEqual(try encodedWorkingCopy(state), before)
    }

    // Goal 2: the toolbar tools of the web editor (Forelder, ↑, ↓, Dupliser, Pakk inn, Slett).

    func testToolbarMovesDuplicatesWrapsAndDeletesInsideAListRow() throws {
        let state = editor(agentCard())
        state.selectNode(path(1, 0, 0, 1))
        var capabilities = state.selectionToolbarCapabilities
        XCTAssertTrue(capabilities.canMoveUp && capabilities.canMoveDown && capabilities.canDuplicate && capabilities.canWrap && capabilities.canDelete)

        state.moveSelection(by: -1)
        XCTAssertEqual(state.selectedNodePath, path(1, 0, 0, 0))
        try assertText(in: state, at: path(1, 0, 0, 0), keypath: "body")

        state.duplicateSelection()
        XCTAssertEqual(state.selectedNodePath, path(1, 0, 0, 1))
        try assertText(in: state, at: path(1, 0, 0, 1), keypath: "body")

        state.wrapSelectionInVStack()
        let wrapped = try XCTUnwrap(state.workingCopy.flatMap { SkeletonTreeQueries.element(in: $0, at: path(1, 0, 0, 1)) })
        guard case .VStack(let stack) = wrapped else { return XCTFail("Expected a wrapping VStack") }
        XCTAssertEqual(stack.elements.count, 1)

        state.deleteSelection()
        XCTAssertEqual(state.selectedNodePath, path(1, 0, 0))

        state.selectParentOfSelection()
        XCTAssertEqual(state.selectedNodePath, path(1, 0))

        state.undo()
        state.undo()
        state.undo()
        state.undo()
        state.selectNode(path(1, 0, 0, 0))
        try assertText(in: state, at: path(1, 0, 0, 0), keypath: "title")
        capabilities = state.selectionToolbarCapabilities
        XCTAssertFalse(capabilities.canMoveUp)
    }

    func testRootHasNoToolbarActions() {
        let state = editor(agentCard())
        state.selectNode(.root)
        XCTAssertEqual(state.selectionToolbarCapabilities, .init())
    }

    func testToolbarSitsAboveTheElementAndBelowWhenThereIsNoRoom() {
        let canvas = CGSize(width: 800, height: 600)
        let size = CGSize(width: 250, height: 34)
        let above = EditorSelectionToolbar.position(for: CGRect(x: 100, y: 200, width: 300, height: 40), toolbarSize: size, in: canvas)
        XCTAssertEqual(above.y, 200 - 6 - 17, accuracy: 0.5)
        let below = EditorSelectionToolbar.position(for: CGRect(x: 100, y: 10, width: 300, height: 40), toolbarSize: size, in: canvas)
        XCTAssertEqual(below.y, 50 + 6 + 17, accuracy: 0.5)
        let clamped = EditorSelectionToolbar.position(for: CGRect(x: 700, y: 200, width: 90, height: 40), toolbarSize: size, in: canvas)
        XCTAssertEqual(clamped.x, 800 - 125, accuracy: 0.5)
    }

    func testLeavesCatchTapsSoButtonsDoNotFireWhileEditing() {
        XCTAssertTrue(EditorSelectionDecoration.catchesTapsAbove(.Button(SkeletonButton(keypath: "a", label: "b"))))
        XCTAssertTrue(EditorSelectionDecoration.catchesTapsAbove(.Text(SkeletonText(text: "x"))))
        XCTAssertFalse(EditorSelectionDecoration.catchesTapsAbove(.List(SkeletonList(keypath: "rows"))))
        XCTAssertFalse(EditorSelectionDecoration.catchesTapsAbove(.VStack(SkeletonVStack(elements: []))))
    }

    private func assertText(in state: EditorState, at path: SkeletonNodePath, keypath: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let element = try XCTUnwrap(state.workingCopy.flatMap { SkeletonTreeQueries.element(in: $0, at: path) }, file: file, line: line)
        guard case .Text(let text) = element else { return XCTFail("Expected Text at \(path), got \(element)", file: file, line: line) }
        XCTAssertEqual(text.keypath, keypath, file: file, line: line)
    }
}
