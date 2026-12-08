// SPDX-License-Identifier: Apache-2.0
// SPDX-FileCopyrightText: Copyright (c) 2026 Stiftelsen Digipomps and HAVEN contributors

import XCTest
import CellBase
@testable import Binding

/// CellProtocol 07ae223 added `TimeInput` and `DateInput` skeleton elements. The skeleton editor must name
/// them, read their modifiers and write modifiers back (a `purposeRef` lives in modifiers), or Binding does
/// not compile against the pin.
final class SkeletonEditorTemporalInputTests: XCTestCase {
    private let ref = "purpose://purpose-refs.read-and-required"

    func testTimeInputIsNamedAndItsModifiersAreReadAndWritten() throws {
        var modifiers = SkeletonModifiers()
        modifiers.purposeRef = ref
        let element = SkeletonElement.TimeInput(SkeletonTimeInput(keypath: "meeting.start", modifiers: modifiers))

        XCTAssertEqual(SkeletonTreeQueries.displayName(for: element), "TimeInput")
        XCTAssertEqual(SkeletonTreeQueries.modifiers(on: element)?.purposeRef, ref)

        let updated = try XCTUnwrap(SkeletonTreeMutations.updateModifier(in: element, at: .root) { $0.purposeRef = nil })
        XCTAssertNil(SkeletonTreeQueries.modifiers(on: updated)?.purposeRef)
        guard case .TimeInput(let input) = updated else { return XCTFail("TimeInput changed kind: \(updated)") }
        XCTAssertEqual(input.keypath, "meeting.start")
        XCTAssertEqual(SkeletonElementParameterCatalog.supportedKeys(for: element), [])
    }

    func testDateInputIsNamedAndItsModifiersAreReadAndWritten() throws {
        let element = SkeletonElement.DateInput(SkeletonDateInput(keypath: "trip.day"))

        XCTAssertEqual(SkeletonTreeQueries.displayName(for: element), "DateInput")
        XCTAssertNil(SkeletonTreeQueries.modifiers(on: element))

        let updated = try XCTUnwrap(SkeletonTreeMutations.updateModifier(in: element, at: .root) { $0.purposeRef = self.ref })
        XCTAssertEqual(SkeletonTreeQueries.modifiers(on: updated)?.purposeRef, ref)
        guard case .DateInput(let input) = updated else { return XCTFail("DateInput changed kind: \(updated)") }
        XCTAssertEqual(input.keypath, "trip.day")
        XCTAssertEqual(SkeletonElementParameterCatalog.supportedKeys(for: element), [])
    }
}
