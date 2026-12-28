// SPDX-License-Identifier: Apache-2.0
// SPDX-FileCopyrightText: Copyright (c) 2026 Stiftelsen Digipomps and HAVEN contributors

import Foundation

/// The app's one engine, and whether this build carries the trial.
@MainActor
enum HavenPlacesRuntime {
    /// Only the staging build on iPhone, until the trial has been judged.
    nonisolated static var trialEnabled: Bool {
        #if os(iOS)
        return (Bundle.main.object(forInfoDictionaryKey: BindingDeviceIngressRolloutPolicy.environmentKey) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "staging"
        #else
        return false
        #endif
    }

    static let engine: HavenPlaceEngine = {
        #if os(iOS)
        let driver = HavenPlaceCoreLocationDriver()
        driver.resumeSession()
        #else
        let driver: HavenPlaceDriver = HavenPlaceUnsupportedDriver()
        #endif
        return HavenPlaceEngine(store: .standard, driver: driver, trialEnabled: trialEnabled)
    }()
}

/// Mac and other devices: places can be shown, nothing is followed.
@MainActor
final class HavenPlaceUnsupportedDriver: HavenPlaceDriver {
    let permission = HavenPlacePermission.unsupported
    var onPermissionChange: (() -> Void)?
    var onArea: ((String, Bool?, Date) -> Void)?
    let inBackground = false
    func askPermission() {}
    func fix() async throws -> HavenPlaceFix { throw HavenPlaceEngine.Failure.noFix }
    func watch(_ places: [HavenPlace]) async {}
    func lastAnswers() async -> [String: Bool] { [:] }
}

#if os(iOS)
import BackgroundTasks
import CoreLocation
import UIKit

/// Areas through `CLMonitor`, one fix at a time through `requestLocation`.
/// `startUpdatingLocation`, `liveUpdates` and background location are not used.
@MainActor
final class HavenPlaceCoreLocationDriver: NSObject, HavenPlaceDriver, CLLocationManagerDelegate {
    private static let monitorName = "HavenMyPlaces"
    private let manager = CLLocationManager()
    /// Apple allows one open instance per name, so it is created once and kept.
    private var monitorTask: Task<CLMonitor, Never>?
    private var eventsTask: Task<Void, Never>?
    /// Since iOS 18 «Alltid» only counts while the app holds one of these, and
    /// without it no crossing is delivered. It must be started with HAVEN open,
    /// or taken again right after iOS has launched HAVEN.
    private var session: CLServiceSession?
    private var watching: [String: HavenPlace] = [:]
    /// `watch` calls run in order; two at once could undo each other.
    private var lastWatch: Task<Void, Never>?
    private var wantsAlways = false
    private var pendingFix: CheckedContinuation<HavenPlaceFix, Error>?
    private var reported: HavenPlacePermission?
    var onPermissionChange: (() -> Void)?
    var onArea: ((String, Bool?, Date) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    /// At launch, before the places have been read: iOS remembers the session
    /// of the closed app for a few seconds only. `watch` drops it if unused.
    func resumeSession() {
        if manager.authorizationStatus == .authorizedAlways, session == nil { session = CLServiceSession(authorization: .always) }
    }

    private func holdSession(_ wanted: Bool) {
        guard wanted, manager.authorizationStatus == .authorizedAlways else {
            session?.invalidate()
            session = nil
            return
        }
        // Renewed whenever HAVEN is open, since one started in the background may not count.
        guard session == nil || !inBackground else { return }
        let previous = session
        session = CLServiceSession(authorization: .always)
        previous?.invalidate()
    }

    var inBackground: Bool { UIApplication.shared.applicationState == .background }

    var permission: HavenPlacePermission {
        switch manager.authorizationStatus {
        case .notDetermined: return .notAsked
        case .authorizedAlways: return manager.accuracyAuthorization == .fullAccuracy ? .always : .imprecise
        case .authorizedWhenInUse: return manager.accuracyAuthorization == .fullAccuracy ? .whileOpen : .imprecise
        default: return .denied
        }
    }

    func askPermission() {
        wantsAlways = true
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse: manager.requestAlwaysAuthorization()
        default: break
        }
    }

    func fix() async throws -> HavenPlaceFix {
        guard pendingFix == nil, permission == .always || permission == .whileOpen else { throw HavenPlaceEngine.Failure.noFix }
        return try await withCheckedThrowingContinuation { continuation in
            pendingFix = continuation
            manager.requestLocation()
        }
    }

    func watch(_ places: [HavenPlace]) async {
        let previous = lastWatch
        let task = Task { @MainActor in
            await previous?.value
            await self.apply(places)
        }
        lastWatch = task
        await task.value
    }

    private func apply(_ places: [HavenPlace]) async {
        holdSession(!places.isEmpty)
        // Never open the monitor before there is something to watch.
        guard !places.isEmpty || monitorTask != nil else { return }
        let monitor = await openMonitor()
        let wanted = Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0) })
        for id in await monitor.identifiers where wanted[id] == nil { await monitor.remove(id) }
        for place in places {
            if let known = watching[place.id] {
                guard !Self.sameArea(known, place) else { continue }
            } else if let condition = await monitor.record(for: place.id)?.condition as? CLMonitor.CircularGeographicCondition,
                      condition.center.latitude == place.latitude, condition.center.longitude == place.longitude, condition.radius == place.radius {
                // Watched since an earlier launch. Adding it again would drop what iOS knows.
                continue
            }
            await monitor.add(CLMonitor.CircularGeographicCondition(
                center: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude), radius: place.radius
            ), identifier: place.id)
        }
        watching = wanted
    }

    private static func sameArea(_ a: HavenPlace, _ b: HavenPlace) -> Bool {
        a.latitude == b.latitude && a.longitude == b.longitude && a.radius == b.radius
    }

    private func openMonitor() async -> CLMonitor {
        if let monitorTask { return await monitorTask.value }
        let task = Task { await CLMonitor(Self.monitorName) }
        monitorTask = task
        let monitor = await task.value
        eventsTask = Task { [weak self] in
            do {
                for try await event in await monitor.events {
                    guard let self else { return }
                    switch event.state {
                    case .satisfied: self.onArea?(event.identifier, true, event.date)
                    case .unsatisfied: self.onArea?(event.identifier, false, event.date)
                    default: self.onArea?(event.identifier, nil, event.date)
                    }
                }
            } catch {}
        }
        return monitor
    }

    func lastAnswers() async -> [String: Bool] {
        guard monitorTask != nil else { return [:] }
        let monitor = await openMonitor()
        var answers: [String: Bool] = [:]
        for id in await monitor.identifiers {
            switch await monitor.record(for: id)?.lastEvent.state {
            case .satisfied: answers[id] = true
            case .unsatisfied: answers[id] = false
            default: break
            }
        }
        return answers
    }

    // MARK: CLLocationManagerDelegate, called on the main thread that created the manager

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            if wantsAlways, self.manager.authorizationStatus == .authorizedWhenInUse {
                wantsAlways = false
                self.manager.requestAlwaysAuthorization()
            }
            // iOS also calls this once at every launch, with nothing changed.
            let current = permission
            defer { reported = current }
            if let reported, reported != current { onPermissionChange?() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        let fix = HavenPlaceFix(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude, accuracy: location.horizontalAccuracy)
        MainActor.assumeIsolated { finish(.success(fix)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { finish(.failure(HavenPlaceEngine.Failure.noFix)) }
    }

    private func finish(_ result: Result<HavenPlaceFix, Error>) {
        let waiting = pendingFix
        pendingFix = nil
        waiting?.resume(with: result)
    }
}

/// Short background moments that renew the 24-hour deadline. iOS decides if
/// and when they come; without them the place becomes unknown, which is honest.
@MainActor
enum HavenPlaceRefresh {
    static let identifier = "org.digipomps.haven.places-refresh"
    private static let interval: TimeInterval = 4 * 60 * 60

    /// Must run before the app has finished launching.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated {
                schedule()
                let work = Task { @MainActor in
                    await HavenPlacesRuntime.engine.start()
                    await HavenPlacesRuntime.engine.confirm(refreshed: true)
                    task.setTaskCompleted(success: !Task.isCancelled)
                }
                task.expirationHandler = { work.cancel() }
            }
        }
    }

    static func schedule() {
        guard !HavenPlacesRuntime.engine.places.places.isEmpty else { return }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date().addingTimeInterval(interval)
        try? BGTaskScheduler.shared.submit(request)
    }
}
#endif

#if os(iOS)
/// Everything the app delegate needs to do, in one call.
@MainActor
enum HavenPlacesLaunch {
    private static var observers: [NSObjectProtocol] = []

    /// iOS also comes this way when it wakes a closed HAVEN because of an area,
    /// and then there may be no screen. Nothing here waits for one.
    static func didFinishLaunching() {
        guard HavenPlacesRuntime.trialEnabled else { return }
        HavenPlaceRefresh.register()
        let engine = HavenPlacesRuntime.engine
        MyPlacesModel.shared.openSettings = {
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
            UIApplication.shared.open(url)
        }
        MyPlacesModel.shared.shareLog = share
        Task { await engine.start() }
        for name in [UIApplication.didBecomeActiveNotification, UIApplication.protectedDataDidBecomeAvailableNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in await engine.start() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in HavenPlaceRefresh.schedule() }
        })
    }

    /// The owner chooses where the log goes; HAVEN sends it nowhere.
    private static func share(_ log: String) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("haven-steder-prove.csv")
        guard (try? Data(log.utf8).write(to: file, options: [.atomic, .completeFileProtection])) != nil,
              let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first,
              var top = window.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = window
        sheet.popoverPresentationController?.sourceRect = CGRect(x: window.bounds.midX, y: window.bounds.midY, width: 1, height: 1)
        sheet.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: file) }
        top.present(sheet, animated: true)
    }
}
#endif
