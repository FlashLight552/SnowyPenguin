import XCTest
@testable import SnowyPenguinCore

final class SemanticVersionTests: XCTestCase {
    func testParsesCommonTagFormats() {
        XCTAssertEqual(SemanticVersion("v1.2.3"), SemanticVersion(major: 1, minor: 2, patch: 3))
        XCTAssertEqual(SemanticVersion("1.2.3"), SemanticVersion(major: 1, minor: 2, patch: 3))
        XCTAssertEqual(SemanticVersion("v1.2"), SemanticVersion(major: 1, minor: 2, patch: 0))
        XCTAssertEqual(SemanticVersion("2"), SemanticVersion(major: 2, minor: 0, patch: 0))
        XCTAssertEqual(SemanticVersion(" v1.0.42 ")?.description, "1.0.42")
        XCTAssertEqual(SemanticVersion("v1.2.3-beta.1")?.prerelease, "beta.1")
    }

    func testRejectsInvalidTags() {
        XCTAssertNil(SemanticVersion(""))
        XCTAssertNil(SemanticVersion("latest"))
        XCTAssertNil(SemanticVersion("v"))
        XCTAssertNil(SemanticVersion("1.2.3.4"))
        XCTAssertNil(SemanticVersion("1.x.3"))
        XCTAssertNil(SemanticVersion("1..3"))
        XCTAssertNil(SemanticVersion("-1.2.3"))
    }

    func testOrdering() {
        let v100 = SemanticVersion("v1.0.0")!
        let v110 = SemanticVersion("v1.1.0")!
        let v1010 = SemanticVersion("v1.0.10")!
        let v103 = SemanticVersion("v1.0.3")!
        let v200 = SemanticVersion("v2.0.0")!
        let beta = SemanticVersion("v2.0.0-beta.1")!

        XCTAssertLessThan(v100, v103)
        XCTAssertLessThan(v103, v1010)
        XCTAssertLessThan(v1010, v110)
        XCTAssertLessThan(v110, beta)
        XCTAssertLessThan(beta, v200)
        XCTAssertFalse(v110 < v110)
        XCTAssertTrue(v110 == SemanticVersion("1.1"))
    }

    func testNewerReleaseIsDetected() {
        let current = SemanticVersion("1.0.0")!
        XCTAssertTrue(SemanticVersion("v1.0.1")! > current)
        XCTAssertTrue(SemanticVersion("v1.1.0")! > current)
        XCTAssertTrue(SemanticVersion("v2.0.0")! > current)
        XCTAssertFalse(SemanticVersion("v1.0.0")! > current)
        XCTAssertFalse(SemanticVersion("v0.9.9")! > current)
        XCTAssertFalse(SemanticVersion("v1.0.0-beta.1")! > current)
    }
}
