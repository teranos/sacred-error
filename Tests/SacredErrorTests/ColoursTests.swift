import XCTest
@testable import SacredError

final class ColoursTests: XCTestCase {
    // 「[Opus 5.5] A severity's colour is the one colours.json gives it.」
    func testASeverityHasItsColour() {
        XCTAssertEqual(Colours.of(.warn), RGB(red: 1, green: 204 / 255.0, blue: 102 / 255.0))
        XCTAssertEqual(Colours.of(.error), Colours.error)
    }
}
