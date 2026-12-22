import XCTest
@testable import RemoteServerCore

final class AdvertisingNameTests: XCTestCase {
    func testComputerNamePreservesUnicodeAndSpaces() {
        XCTAssertEqual(RemoteServer.advertisingName(override: nil, computerName: " DTW 的 MacBook Air\n"), "DTW 的 MacBook Air")
        XCTAssertEqual(RemoteServer.advertisingName(override: nil, computerName: "桌面 🖥️"), "桌面 🖥️")
    }

    func testOverrideAndFallback() {
        XCTAssertEqual(RemoteServer.advertisingName(override: "Studio", computerName: "Mac"), "Studio")
        XCTAssertEqual(RemoteServer.advertisingName(override: "  ", computerName: "Mac"), "Mac")
        XCTAssertEqual(RemoteServer.advertisingName(override: nil, computerName: " \n\0"), "MyMac")
        XCTAssertEqual(RemoteServer.advertisingName(override: nil, computerName: nil), "MyMac")
    }
}
