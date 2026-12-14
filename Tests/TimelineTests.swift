import XCTest
@testable import ZMFAfterFX

final class TimelineTests: XCTestCase {
    func testSplitReverseVideo() throws {
        var l = Layer(kind:"video")
        l.length = 5
        l.offset = 8
        l.speed = -1.5
        l.keys[0].curve = "Linear"
        l.keys[1].value.scale = 2
        let (a,b) = try XCTUnwrap(l.divided(at:2))
        XCTAssertEqual(a.length+b.length,5)
        XCTAssertEqual(b.offset,5)
        XCTAssertNotEqual(a.id,b.id)
        XCTAssertEqual(a.style(1),b.style(0))
        XCTAssertEqual(b.style(0.5).scale,1.7,accuracy:1e-7)
        l.locked = true
        XCTAssertNil(l.divided(at:2))
    }
}
