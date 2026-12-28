// SPDX-License-Identifier: Apache-2.0
// SPDX-FileCopyrightText: Copyright (c) 2026 Stiftelsen Digipomps and HAVEN contributors

import Foundation
import XCTest
@testable import Binding

final class HavenPlacesTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func after(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    private func twoPlaces() throws -> HavenPlaces {
        var places = HavenPlaces()
        try places.add(name: "Alfa", latitude: 10, longitude: 10, radius: 200, id: "a")
        try places.add(name: "Beta", latitude: 20, longitude: 20, radius: 100, id: "b")
        return places
    }

    // Refusals first.

    func testTheTwentyFirstPlaceIsRefused() throws {
        var places = HavenPlaces()
        for index in 0..<20 { try places.add(name: "Sted \(index)", latitude: 1, longitude: 1, radius: 200) }
        XCTAssertThrowsError(try places.add(name: "En til", latitude: 1, longitude: 1, radius: 200)) { XCTAssertEqual($0 as? HavenPlaceError, .tooMany) }
        XCTAssertEqual(places.places.count, 20)
    }

    func testBadNamesAndAreasAreRefused() throws {
        var places = try twoPlaces()
        let cases: [(String, Double, Double, HavenPlaceError)] = [
            ("  ", 1, 200, .emptyName), ("alfa", 1, 200, .nameInUse), ("haven:elsewhere", 1, 200, .reservedName),
            (String(repeating: "x", count: 257), 1, 200, .nameTooLong), ("Ny", 91, 200, .invalidArea), ("Ny", .nan, 200, .invalidArea), ("Ny", 1, 10, .invalidArea)
        ]
        for (name, latitude, radius, expected) in cases {
            XCTAssertThrowsError(try places.add(name: name, latitude: latitude, longitude: 1, radius: radius)) { XCTAssertEqual($0 as? HavenPlaceError, expected) }
        }
        XCTAssertEqual(places.places.count, 2)
    }

    func testSilenceAboutAnAreaIsUnknownNotElsewhere() throws {
        var places = try twoPlaces()
        places.observe(placeID: "a", isInside: false, at: start)
        XCTAssertEqual(places.effective(at: start), .unknown)
        XCTAssertTrue(places.observe(placeID: "b", isInside: false, at: start))
        XCTAssertEqual(places.effective(at: start), .elsewhere)
    }

    func testOldEvidenceIsUnknown() throws {
        var places = try twoPlaces()
        places.observe(placeID: "a", isInside: true, at: start)
        XCTAssertEqual(places.effective(at: after(23 * 60)), .at(placeID: "a"))
        XCTAssertEqual(places.effective(at: after(24 * 60)), .unknown)
        places.confirm(at: after(25 * 60))
        XCTAssertEqual(places.effective(at: after(25 * 60)), .unknown, "Et utløpt sted skal ikke vekkes til live uten ny måling")
    }

    func testConfirmationMovesTheDeadlineButNotTheArrival() throws {
        var places = try twoPlaces()
        places.observe(placeID: "a", isInside: true, at: start)
        places.confirm(at: after(20 * 60))
        XCTAssertEqual(places.effective(at: after(40 * 60)), .at(placeID: "a"))
        XCTAssertEqual(places.changedAt, start)
    }

    func testRepeatedAnswerIsNotANewArrival() throws {
        var places = try twoPlaces()
        XCTAssertTrue(places.observe(placeID: "a", isInside: true, at: start))
        XCTAssertFalse(places.observe(placeID: "a", isInside: true, at: after(5)))
        XCTAssertEqual(places.changedAt, start)
        let restored = try JSONDecoder().decode(HavenPlaces.self, from: JSONEncoder().encode(places))
        var afterRestart = restored
        XCTAssertFalse(afterRestart.observe(placeID: "a", isInside: true, at: after(6)), "Omstart skal ikke gi falsk ankomst")
    }

    func testTheSmallestAreaWinsWhenTheyOverlap() throws {
        var places = try twoPlaces()
        places.observe(placeID: "a", isInside: true, at: start)
        places.observe(placeID: "b", isInside: true, at: after(1))
        XCTAssertEqual(places.effective(at: after(1)), .at(placeID: "b"))
        places.observe(placeID: "b", isInside: false, at: after(2))
        XCTAssertEqual(places.effective(at: after(2)), .at(placeID: "a"))
    }

    func testTheOwnersWordsHoldUntilTheNextCrossing() throws {
        var places = try twoPlaces()
        places.observe(placeID: "a", isInside: true, at: start)
        places.observe(placeID: "b", isInside: false, at: start)
        try places.correct(to: .elsewhere, at: after(1))
        places.observe(placeID: "a", isInside: true, at: after(2))
        XCTAssertEqual(places.effective(at: after(2)), .elsewhere, "En gjentatt melding er ikke en passering")
        places.observe(placeID: "a", isInside: false, at: after(3))
        places.observe(placeID: "a", isInside: true, at: after(4))
        XCTAssertEqual(places.effective(at: after(4)), .at(placeID: "a"))
        XCTAssertThrowsError(try places.correct(to: .at(placeID: "borte"), at: after(5)))
    }

    func testPauseAndLostPermissionAreUnknown() throws {
        var places = try twoPlaces()
        places.observe(placeID: "a", isInside: true, at: start)
        places.pause(at: after(1))
        XCTAssertFalse(places.observe(placeID: "a", isInside: true, at: after(2)))
        XCTAssertEqual(places.effective(at: after(2)), .unknown)
        XCTAssertEqual(places.places.count, 2)
        places.resume(at: after(3))
        places.observe(placeID: "a", isInside: true, at: after(4))
        XCTAssertEqual(places.effective(at: after(4)), .at(placeID: "a"))
        places.loseTrack(at: after(5))
        XCTAssertEqual(places.effective(at: after(5)), .unknown)
    }

    func testDeletingThePlaceYouAreAtLeavesNothingBehind() throws {
        var places = try twoPlaces()
        places.observe(placeID: "a", isInside: true, at: start)
        places.remove(id: "a", at: after(1))
        XCTAssertEqual(places.effective(at: after(1)), .unknown)
        XCTAssertFalse(places.observe(placeID: "a", isInside: true, at: after(2)))
        let file = String(decoding: try JSONEncoder().encode(places), as: UTF8.self)
        XCTAssertFalse(file.contains("Alfa"))
    }

    // The trial.

    private func entry(_ kind: HavenPlaceTrial.Kind, _ minute: Double, handled: Double? = nil, place: String? = nil) -> HavenPlaceTrial.Entry {
        .init(kind: kind, at: after(minute), handledAt: after(handled ?? minute), place: place, inBackground: true, sinceBoot: 60, note: nil)
    }

    func testTrialCountsLateAndMissedCrossings() {
        var trial = HavenPlaceTrial()
        trial.append(entry(.phoneArrived, 0, place: "Alfa")); trial.append(entry(.markArrived, 2))
        trial.append(entry(.markLeft, 100)); trial.append(entry(.phoneLeft, 101, handled: 115, place: "Alfa"))
        trial.append(entry(.markArrived, 200)); trial.append(entry(.phoneLeft, 201, place: "Alfa"))
        XCTAssertEqual(trial.crossings.map(\.delay), [0, TimeInterval(15 * 60), nil])
        let score = trial.score(at: after(300))
        XCTAssertEqual(score.inTime, 1); XCTAssertEqual(score.judged, 3)
        XCTAssertEqual(trial.score(at: after(210)).judged, 2, "En fersk passering dømmes ikke før fristen")
    }

    func testOneReportCannotCountForTwoPresses() {
        var trial = HavenPlaceTrial()
        trial.append(entry(.markArrived, 0)); trial.append(entry(.markArrived, 1)); trial.append(entry(.phoneArrived, 2, place: "Alfa"))
        XCTAssertEqual(trial.crossings.filter { $0.noticedAt != nil }.count, 1)
    }

    func testTheSharedLogHasNoCoordinates() throws {
        var places = HavenPlaces()
        try places.add(name: "Al,\"fa", latitude: 12.345678, longitude: 98.765432, radius: 200, id: "a")
        var trial = HavenPlaceTrial()
        trial.append(entry(.phoneArrived, 0, place: places.places[0].name))
        let log = trial.csv()
        XCTAssertFalse(log.contains("12.345")); XCTAssertFalse(log.contains("98.765"))
        XCTAssertTrue(log.contains("\"Al,\"\"fa\""))
    }
}
