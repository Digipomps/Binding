// SPDX-License-Identifier: Apache-2.0
// SPDX-FileCopyrightText: Copyright (c) 2026 Stiftelsen Digipomps and HAVEN contributors

import CellBase
import Foundation
import XCTest
@testable import Binding

/// Stands in for iOS.
@MainActor
final class FakePlaceDriver: HavenPlaceDriver {
    var permission = HavenPlacePermission.always { didSet { if permission != oldValue { onPermissionChange?() } } }
    var onPermissionChange: (() -> Void)?
    var onArea: ((String, Bool?, Date) -> Void)?
    var inBackground = false
    var nextFix: HavenPlaceFix? = HavenPlaceFix(latitude: 12.345678, longitude: 98.765432, accuracy: 10)
    var answers: [String: Bool] = [:]
    private(set) var fixes = 0
    private(set) var asked = 0
    private(set) var watched: [HavenPlace] = []
    func askPermission() { asked += 1 }
    func fix() async throws -> HavenPlaceFix {
        fixes += 1
        guard let nextFix else { throw HavenPlaceEngine.Failure.noFix }
        return nextFix
    }
    func watch(_ places: [HavenPlace]) async { watched = places }
    func lastAnswers() async -> [String: Bool] { answers }
}

@MainActor
final class MyPlacesTests: XCTestCase {
    private var file: URL!
    private var driver: FakePlaceDriver!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("places-\(UUID().uuidString)/places.json")
        driver = FakePlaceDriver()
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

    private func engine(trial: Bool = true) -> HavenPlaceEngine {
        HavenPlaceEngine(store: HavenPlaceStore(file: file), driver: driver, trialEnabled: trial, now: { self.clock }, sinceBoot: { 60 })
    }
    private func press(_ model: MyPlacesModel, _ action: String, _ extra: Object = [:]) async -> String {
        var payload = extra
        payload["do"] = .string(action)
        let answer = await model.handle(key: "act", value: .object(payload))
        guard case let .object(object) = answer, case let .string(status)? = object["status"] else { return "?" }
        return status
    }
    private func text(_ model: MyPlacesModel) async throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(await model.surface().state()), as: UTF8.self)
    }

    // Refusals first.

    func testAnUnreadableFileIsNeverOverwritten() async throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("låst".utf8).write(to: file)
        let engine = engine()
        await engine.start()
        XCTAssertFalse(engine.isLoaded)
        do { try await engine.addPlaceHere(name: "Alfa", radius: 200); XCTFail("skulle vært avvist") } catch {}
        driver.onArea?("a", true, clock)
        XCTAssertEqual(try Data(contentsOf: file), Data("låst".utf8))
        let state = try await text(MyPlacesModel(engine: engine, now: { self.clock }))
        XCTAssertTrue(state.contains("Stedene er låst"))
    }

    func testABadNameNeverAsksThePhoneWhereItIs() async throws {
        let engine = engine()
        await engine.start()
        do { try await engine.addPlaceHere(name: " ", radius: 200); XCTFail("skulle vært avvist") } catch { XCTAssertEqual(error as? HavenPlaceError, .emptyName) }
        XCTAssertEqual(driver.fixes, 0)
    }

    func testAnImpreciseFixIsNotSaved() async throws {
        let engine = engine()
        await engine.start()
        driver.nextFix?.accuracy = 1_500
        do { try await engine.addPlaceHere(name: "Alfa", radius: 200); XCTFail("skulle vært avvist") } catch {}
        XCTAssertTrue(engine.places.places.isEmpty)
    }

    func testUnknownActionsAndTrialButtonsOutsideTheTrialChangeNothing() async throws {
        let engine = engine(trial: false)
        await engine.start()
        let model = MyPlacesModel(engine: engine, now: { self.clock })
        for (action, extra) in [("noe", [:]), ("trialMark", ["value": .string("arrived")]), ("trialShare", [:]), ("delete", [:]), ("save", [:]), ("set", [:])] as [(String, Object)] {
            let status = await press(model, action, extra)
            XCTAssertEqual(status, "error", action)
        }
        let plain = await model.handle(key: "act", value: .string("new"))
        guard case let .object(answer) = plain, case .string("error")? = answer["status"] else { return XCTFail("skulle vært avvist") }
        XCTAssertNil(engine.trial)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    // The way through.

    func testMakingAPlaceWatchesItAndSurvivesARestart() async throws {
        let first = engine()
        await first.start()
        let model = MyPlacesModel(engine: first, now: { self.clock })
        _ = await press(model, "new")
        _ = await model.handle(key: "draft.setName", value: .string("Hjemme"))
        _ = await press(model, "radius", ["value": .string("500 m")])
        let saved = await press(model, "save")
        XCTAssertEqual(saved, "ok")
        XCTAssertEqual(driver.fixes, 1)
        XCTAssertEqual(driver.watched.map(\.radius), [500])
        let id = try XCTUnwrap(first.places.places.first?.id)
        driver.onArea?(id, true, clock)
        XCTAssertEqual(first.current, .at(placeID: id))

        driver.inBackground = true
        let second = engine()
        await second.start()
        XCTAssertEqual(second.current, .at(placeID: id))
        driver.onArea?(id, false, clock)
        XCTAssertEqual(second.current, .elsewhere)
        XCTAssertEqual(second.trial?.entries.map(\.kind).suffix(2), [.launchedInBackground, .phoneLeft])
    }

    func testCoordinatesNeverReachTheSurfaceTheLogOrTheAnswers() async throws {
        let engine = engine()
        await engine.start()
        let model = MyPlacesModel(engine: engine, now: { self.clock })
        var shared = ""
        model.shareLog = { shared = $0 }
        _ = await press(model, "new")
        _ = await model.handle(key: "draft.setName", value: .string("Hjemme"))
        _ = await press(model, "save")
        let id = try XCTUnwrap(engine.places.places.first?.id)
        driver.onArea?(id, false, clock); driver.onArea?(id, true, clock)
        _ = await press(model, "trialMark", ["value": .string("arrived")])
        _ = await press(model, "trialShare")
        XCTAssertTrue(shared.contains("Hjemme"))
        var seen = shared + (try await text(model))
        for action in ["edit", "askDelete"] {
            _ = await press(model, action, ["place": .string(id)])
            seen += try await text(model)
        }
        XCTAssertTrue(String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("12.345678"), "Prøven må faktisk ha et kartpunkt å lete etter")
        for secret in ["12.34", "98.76", "latitude", "longitude"] { XCTAssertFalse(seen.contains(secret), secret) }
    }

    func testLosingPermissionMakesThePlaceUnknownAndStopsWatching() async throws {
        let engine = engine()
        await engine.start()
        try await engine.addPlaceHere(name: "Alfa", radius: 200)
        driver.onArea?(engine.places.places[0].id, true, clock)
        driver.permission = .denied
        XCTAssertEqual(engine.current, .unknown)
        for _ in 0..<50 where !driver.watched.isEmpty { await Task.yield() }
        XCTAssertTrue(driver.watched.isEmpty)
        let state = try await text(MyPlacesModel(engine: engine, now: { self.clock }))
        XCTAssertTrue(state.contains("Åpne Innstillinger"))
    }

    func testARefreshRenewsOnlyWhenIOSStillAgrees() async throws {
        let engine = engine()
        await engine.start()
        try await engine.addPlaceHere(name: "Alfa", radius: 200)
        let id = engine.places.places[0].id
        driver.onArea?(id, true, clock)
        clock += 20 * 3600
        driver.answers = [id: true]
        await engine.confirm(refreshed: true)
        clock += 20 * 3600
        XCTAssertEqual(engine.current, .at(placeID: id))
        driver.answers = [:]
        await engine.confirm(refreshed: true)
        clock += 5 * 3600
        XCTAssertEqual(engine.current, .unknown)
    }

    func testTextTypedButNotSentIsSavedAndDoesNotLeakIntoTheNextPlace() async throws {
        let engine = engine()
        await engine.start()
        let model = MyPlacesModel(engine: engine, now: { self.clock })
        var field = "fra sist", refreshes = 0
        model.screen = .init(typedName: { field }, showName: { field = $0 }, refresh: { refreshes += 1 })
        _ = await press(model, "new")
        XCTAssertEqual(field, "")
        field = "Hjemme"
        _ = await press(model, "save")
        XCTAssertEqual(engine.places.places.map(\.name), ["Hjemme"])
        _ = await press(model, "new")
        XCTAssertEqual(field, "")
        refreshes = 0
        driver.onArea?(engine.places.places[0].id, true, clock)
        XCTAssertEqual(refreshes, 1, "En ankomst skal vises uten at eieren trykker")
    }

    func testACrossingToldWhileTheFileWasLockedIsTakenAtTheNextStart() async throws {
        let first = engine()
        await first.start()
        try await first.addPlaceHere(name: "Alfa", radius: 200)
        let id = first.places.places[0].id
        driver.onArea?(id, false, clock)
        driver.answers = [id: true]
        let second = engine()
        driver.onArea?(id, true, clock)
        await second.start()
        XCTAssertEqual(second.current, .at(placeID: id))
        XCTAssertEqual(second.trial?.entries.filter { $0.kind == .phoneArrived }.count, 1)
    }

    func testPauseStopsWatchingAndKeepsThePlaces() async throws {
        let engine = engine()
        await engine.start()
        try await engine.addPlaceHere(name: "Alfa", radius: 200)
        try await engine.pause()
        XCTAssertTrue(driver.watched.isEmpty)
        XCTAssertEqual(engine.places.places.count, 1)
        try await engine.resume()
        XCTAssertEqual(driver.watched.count, 1)
    }

    func testDeletingNeedsTwoPressesAndLeavesNoCoordinates() async throws {
        let engine = engine()
        await engine.start()
        try await engine.addPlaceHere(name: "Alfa", radius: 200)
        let model = MyPlacesModel(engine: engine, now: { self.clock })
        _ = await press(model, "askDelete", ["place": .string(engine.places.places[0].id)])
        XCTAssertEqual(engine.places.places.count, 1)
        _ = await press(model, "delete")
        XCTAssertTrue(engine.places.places.isEmpty)
        XCTAssertFalse(String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("12.345678"))
    }

    func testTheApprovedSkeletonDecodesAndEveryButtonIsAnActionTheCellKnows() async throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Binding/Places/MyPlaces.cellconfiguration.json")
        let configuration = try JSONDecoder().decode(CellConfiguration.self, from: Data(contentsOf: source))
        XCTAssertEqual(configuration.name, "Stedene mine")
        // The decoder replaces an element it refuses with an error text instead of failing.
        let drawn = String(decoding: try JSONEncoder().encode(configuration.skeleton), as: UTF8.self)
        for ref in ["merke.ukjent", "merke.steder", "bruke.reagere"] { XCTAssertTrue(drawn.contains("posisjon-i-perspective.\(ref)"), ref) }
        XCTAssertEqual(configuration.cellReferences?.first?.endpoint, MyPlacesSurface.endpoint)

        let engine = engine()
        await engine.start()
        try await engine.addPlaceHere(name: "Alfa", radius: 200)
        let model = MyPlacesModel(engine: engine, now: { self.clock })
        let id: Object = ["place": .string(engine.places.places[0].id)]
        var found = Set<String>()
        for (action, extra) in [("cancel", [:]), ("new", [:]), ("edit", id), ("askDelete", id), ("correct", [:])] as [(String, Object)] {
            _ = await press(model, action, extra)
            let state = try await text(model)
            for piece in state.components(separatedBy: "\"do\":\"").dropFirst() { found.insert(String(piece.prefix { $0 != "\"" })) }
        }
        XCTAssertTrue(found.isSubset(of: MyPlacesSurface.actions), "\(found.subtracting(MyPlacesSurface.actions))")
        XCTAssertTrue(found.isSuperset(of: ["new", "edit", "save", "delete", "set", "trialMark", "trialShare"]))
    }
}
