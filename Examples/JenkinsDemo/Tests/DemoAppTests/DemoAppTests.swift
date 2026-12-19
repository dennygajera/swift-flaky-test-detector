import XCTest
import DemoApp

final class DemoAppTests: XCTestCase {
    func testLogin() {
        XCTAssertTrue(DemoOutcomes.login)
    }

    func testPayment() {
        XCTAssertTrue(DemoOutcomes.payment)
    }

    func testSearch() {
        XCTAssertTrue(DemoOutcomes.search)
    }

    func testProfile() {
        XCTAssertTrue(DemoOutcomes.profile)
    }

    func testSettings() {
        XCTAssertTrue(DemoOutcomes.settings)
    }
}
