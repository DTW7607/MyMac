import RemoteProtocol
import XCTest

@testable import RemoteServerCore

final class KeyInjectorTests: XCTestCase {
    func testVolumeKeysAndNotches() throws {
        for target in 0...100 {
            for current in 0...100 {
                let plan = VolumeStep(current: Float32(current) / 100, target: target)
                if current == target { XCTAssertNil(plan); continue }
                let step = try XCTUnwrap(plan)
                XCTAssertTrue((0...1).contains(step.anchor))
                if current > target && target > 0 {
                    XCTAssertLessThanOrEqual(step.anchor, Float32(current) / 100)
                }
                let landing = step.anchor + (step.command == .volumeUp ? 1 : -1) / Float32(16)
                XCTAssertTrue((0...1).contains(landing))
                XCTAssertLessThan(abs(landing - Float32(target) / 100), 0.063)
            }
        }
        XCTAssertEqual(VolumeStep(current: 1, target: 0)?.command, .volumeDown)
        XCTAssertEqual(VolumeStep(current: 0, target: 100)?.command, .volumeUp)
        XCTAssertNil(VolumeStep(current: .nan, target: 10))
        XCTAssertNil(VolumeStep(current: 0.2, target: 101))
    }

    func testEveryCommandHasExactlyOneMacAction() {
        let system: [Command: Int] = [
            .volumeUp: 0, .volumeDown: 1, .brightnessUp: 2, .brightnessDown: 3,
            .playPause: 16, .nextTrack: 17, .previousTrack: 18,
        ]
        for command in Command.allCases {
            XCTAssertEqual(command.systemKey, system[command], "\(command)")
            XCTAssertNotEqual(command.keyCode == nil, command.systemKey == nil, "\(command)")
        }
        XCTAssertEqual(Command.mid.keyCode, 49)
    }
}
