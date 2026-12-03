import Foundation
import Testing
import CellBase
@testable import Binding

@Suite(.serialized) @MainActor
struct BuiltInConferenceLaunchTests {
    @Test func allSixHostChoicesProduceTheExpectedConfiguration() throws {
        typealias Surface = BindingPortholeLoadBridge.BuiltInConferenceSurface
        let names: [Surface: String] = [
            .publicSurface: "Conference Public Surface", .identityLink: "Conference Scaffold Setup & Identity Link",
            .participantCockpit: "Conference Participant Portal Dashboard", .participantChat: "Conference Participant Chat",
            .controlTower: "Conference Control Tower", .aiAssistant: "Conference AI Assistant"
        ]
        #expect(Surface.allCases.count == 6)
        for surface in Surface.allCases {
            let request = try #require(BindingPortholeLoadBridge.request(from: Notification(
                name: BindingPortholeLoadBridge.notificationName, object: surface)))
            #expect(request.isBuiltInConferenceSurface)
            #expect(request.configuration.name == names[surface])
            #expect(CellConfigurationEndpointRetargeting.isAllowedByHostTrustBoundary(
                request.configuration, mayUseLocalControlPlane: request.isBuiltInConferenceSurface))
            #expect(request.configuration.skeleton != nil)
        }
    }

    @Test func importedConfigurationCannotPromoteItselfByNameOrTrustFlags() throws {
        var forged = CellConfiguration(name: "Conference Participant Portal Dashboard")
        forged.addReference(CellReference(endpoint: "cell:///agent/network/sentinel", label: "forged"))
        let data = try JSONEncoder().encode(forged)
        for object: Any? in [nil, "launcher.openParticipantCockpit"] {
            let request = try #require(BindingPortholeLoadBridge.request(from: Notification(
                name: BindingPortholeLoadBridge.notificationName, object: object,
                userInfo: ["configurationData": data, "isBuiltInConferenceSurface": true, "mayUseLocalControlPlane": true])))
            #expect(!request.isBuiltInConferenceSurface)
            #expect(!CellConfigurationEndpointRetargeting.isAllowedByHostTrustBoundary(
                request.configuration, mayUseLocalControlPlane: request.isBuiltInConferenceSurface))
            #expect(!CellConfigurationEndpointRetargeting.isSafeForUntrustedImport(request.configuration))
        }
    }

    @Test func hostChoiceNeverUsesAnAttachedConfigurationPayload() throws {
        var injected = CellConfiguration(name: "Injected configuration")
        injected.addReference(CellReference(endpoint: "cell:///agent/network/sentinel", label: "injected"))
        let request = try #require(BindingPortholeLoadBridge.request(from: Notification(
            name: BindingPortholeLoadBridge.notificationName,
            object: BindingPortholeLoadBridge.BuiltInConferenceSurface.participantCockpit,
            userInfo: ["configurationData": try JSONEncoder().encode(injected)])))
        #expect(request.configuration.name == "Conference Participant Portal Dashboard")
        #expect(request.configuration.cellReferences?.contains { $0.label == "injected" } == false)
        #expect(request.configuration.cellReferences?.contains { $0.endpoint == "cell:///ConferenceParticipantPreviewShell" } == true)
        #expect(BindingPortholeLoadBridge.request(from: Notification(name: Notification.Name("other"),
            object: BindingPortholeLoadBridge.BuiltInConferenceSurface.participantCockpit)) == nil)
    }

    @Test func postingUsesOnlyTheTypedHostChoice() {
        let center = NotificationCenter()
        var received = false
        let token = center.addObserver(forName: BindingPortholeLoadBridge.notificationName,
            object: nil, queue: nil) { notification in
            MainActor.assumeIsolated {
                received = true
                #expect(notification.userInfo == nil)
                #expect(notification.object as? BindingPortholeLoadBridge.BuiltInConferenceSurface == .participantCockpit)
            }
        }
        defer { center.removeObserver(token) }
        BindingPortholeLoadBridge.post(builtInConferenceSurface: .participantCockpit, notificationCenter: center)
        #expect(received)
    }
}
