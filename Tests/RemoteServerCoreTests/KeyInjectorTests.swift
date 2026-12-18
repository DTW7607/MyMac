import RemoteProtocol
import XCTest

@testable import RemoteServerCore

final class KeyInjectorTests: XCTestCase {
    func testSliderReversalKeepsOnlyTheNewestAbsoluteValue() throws {
        var previews = SliderPreviews()
        let now = ContinuousClock.now
        for channel in SliderChannel.allCases {
            let job = try XCTUnwrap(previews.offer(channel, percent: 70, now: now))
            XCTAssertNil(previews.offer(channel, percent: 95, now: now))
            XCTAssertNil(previews.offer(channel, percent: 19, now: now + .milliseconds(90)))
            XCTAssertEqual(previews.take(channel, job: job, now: now + .milliseconds(110)), 19)
            XCTAssertNil(previews.take(channel, job: job, now: now + .milliseconds(111)))
        }
    }

    func testReleaseAndExpiryDiscardOnlyStaleSamples() throws {
        var previews = SliderPreviews()
        let now = ContinuousClock.now
        let old = try XCTUnwrap(previews.offer(.volume, percent: 10, now: now))
        let other = try XCTUnwrap(previews.offer(.brightness, percent: 80, now: now))
        previews.cancel(.volume)
        let fresh = try XCTUnwrap(previews.offer(.volume, percent: 5, now: now))
        XCTAssertNil(previews.take(.volume, job: old, now: now))
        XCTAssertEqual(previews.take(.volume, job: fresh, now: now), 5)
        XCTAssertNil(previews.take(.brightness, job: other, now: now + .milliseconds(101)))
        XCTAssertNotNil(previews.offer(.brightness, percent: 35, now: now + .milliseconds(105)))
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
