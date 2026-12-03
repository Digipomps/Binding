import XCTest
@testable import Binding

/// HD-0529 feil 3: every route Samtaler calls must pass the native transport's
/// allow-list, or A2 is refused on the device before it reaches the scaffold.
final class SamtalerTransportRoutesTests: XCTestCase {
    func testEverySamtalerRouteIsAllowedByTheNativeTransport() {
        let used = Set(BindingPersonalChatHubCell.samtalerRoutes.values)
            .union([BindingPersonalChatHubCell.samtalerSendRoute])
        let refused = used.subtracting(BindingNativeChatTransport.allowedPaths)
        XCTAssertEqual(refused, [], "routes refused by BindingNativeChatTransport: \(refused.sorted())")
    }
}
