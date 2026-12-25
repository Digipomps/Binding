import XCTest
import CellBase
@testable import Binding

final class MeldFeilTests: XCTestCase {
    func testDraftUsesOnlyPreviewFieldsAndStripsCredentials() throws {
        let help: Object = [
            "activeSurfaceName": .string("Hvelv"),
            "surfaceDescription": .string("Egne notater"),
            "sourceEndpoint": .string("cell://user:SECRET@host/VaultStudio?access_token=SECRET#SECRET"),
            "editorMode": .string("view"),
            "userContextSummary": .string("SECRET"),
            "permissionSummary": .string("SECRET"),
            "document": .object(["text": .string("SECRET")])
        ]
        let draft = MeldFeil.draft(
            help: help, navigation: ["Bibliotek"],
            lastError: "Feil 403 https://user:SECRET@host/path?code=SECRET#SECRET",
            device: "iPhone", screen: CGSize(width: 390, height: 844),
            version: "1.2", build: "42", now: Date(timeIntervalSince1970: 0), language: "nb"
        )
        XCTAssertEqual(draft, [
            "activeSurfaceName": .string("Hvelv"),
            "surfaceDescription": .string("Egne notater"),
            "sourceCellEndpoint": .string("cell:///VaultStudio"),
            "editorMode": .string("Visning"),
            "navigationStack": .list([.string("Bibliotek"), .string("Hvelv")]),
            "lastError": .string("Feil 403 [lenke]"),
            "client": .string("Binding, iPhone, 390 × 844 pt"),
            "version": .string("1.2 (42)"),
            "timestamp": .string("1970-01-01T00:00:00Z"),
            "language": .string("nb")
        ])
        let encoded = try JSONEncoder().encode(draft)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("SECRET"))
    }

    func testRejectsArbitraryPathsAndRedactsLinksOutsideSourceField() throws {
        let draft = MeldFeil.draft(
            help: [
                "sourceEndpoint": .string("https://host/share/SECRET"),
                "surfaceDescription": .string("Se cell:///Vault?session=SECRET")
            ],
            navigation: ["wss://host/bridgehead/Vault#SECRET"], lastError: nil,
            device: "Mac", screen: CGSize(width: 1440, height: 900), version: "2", build: "3"
        )
        XCTAssertNil(draft["sourceCellEndpoint"])
        XCTAssertNil(draft["lastError"])
        XCTAssertEqual(draft["client"], .string("Binding, Mac, 1440 × 900 pt"))
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(draft), as: UTF8.self).contains("SECRET"))
    }

    func testPolicyOnlyAllowsExpectedRemoteFormWithoutInitializerWrites() {
        func form(_ endpoint: String) -> CellConfiguration {
            var form = CellConfiguration(name: "Meld feil eller ønske")
            form.uuid = "b8744d9b-5513-44c7-a252-7d871ceb36ea"
            form.discovery = CellConfigurationDiscovery(sourceCellEndpoint: endpoint, sourceCellName: "MeldFeilCell")
            var reference = CellReference(endpoint: endpoint, label: "meldFeil")
            reference.setKeysAndValues = [KeyValue(key: "state")]
            form.addReference(reference)
            form.skeleton = .VStack(SkeletonVStack(elements: []))
            return form
        }

        let valid = form("cell://haven.digipomps.org/MeldFeil")
        XCTAssertTrue(BindingPersonalCopilotV1Policy.isAllowedInPersonalCopilotV1(valid))
        for wrong in ["cell:///MeldFeil", "cell://example.org/MeldFeil", "cell://haven.digipomps.org/FeedbackInbox"] {
            XCTAssertFalse(BindingPersonalCopilotV1Policy.isAllowedInPersonalCopilotV1(form(wrong)))
        }
        var modified = valid
        modified.cellReferences?[0].setKeysAndValues.append(KeyValue(key: "send", value: .object([:])))
        XCTAssertFalse(BindingPersonalCopilotV1Policy.isAllowedInPersonalCopilotV1(modified))
    }
}
