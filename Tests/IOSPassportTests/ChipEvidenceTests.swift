import XCTest
@testable import IOSPassport

final class ChipEvidenceTests: XCTestCase {
    private let challenge = Data([1, 2, 3, 4, 5, 6, 7, 8])
    private let files: [ChipFile: Data] = [
        .com: Data([0x60, 0x01, 0x00]), .dg1: Data([0x61, 0x01, 0x00]), .sod: Data([0x77, 0x01, 0x00]),
    ]

    private func evidence(_ files: [ChipFile: Data], signature: Data? = nil) throws -> ChipEvidence {
        try ChipEvidence(
            challenge: challenge, files: files, activeAuthenticationSignature: signature,
            accessProtocol: .paceGM, chipAuthentication: .passed)
    }

    func testJsonMatchesTheDocumentedShape() throws {
        var all = files
        all[.dg15] = Data([0x6F, 0x01, 0x00])
        let body = try evidence(all, signature: Data([0xAA, 0xBB])).jsonData()
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])

        XCTAssertEqual(json["challenge"] as? String, challenge.base64EncodedString())
        XCTAssertEqual(json["accessProtocol"] as? String, "PACE-GM")
        XCTAssertEqual(json["chipAuthentication"] as? String, "passed")
        XCTAssertEqual(json["reader"] as? [String: String], ["library": "ios-passport", "version": ChipEvidence.version])
        XCTAssertEqual((json["activeAuthentication"] as? [String: String])?["signature"], Data([0xAA, 0xBB]).base64EncodedString())

        let sent = try XCTUnwrap(json["files"] as? [String: Any])
        XCTAssertEqual(Set(sent.keys), ["com", "dg1", "dg14", "dg15", "sod"])
        XCTAssertEqual(sent["dg1"] as? String, Data([0x61, 0x01, 0x00]).base64EncodedString())
        XCTAssertTrue(sent["dg14"] is NSNull, "a file the chip does not have is null, not left out")
    }

    func testNoSignatureWithoutTheKeyItIsCheckedAgainst() throws {
        let body = try evidence(files, signature: Data([0xAA])).jsonData()
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertTrue(json["activeAuthentication"] is NSNull)
    }

    func testAnEmptySignatureIsNoSignature() throws {
        var all = files
        all[.dg15] = Data([0x6F, 0x01, 0x00])
        XCTAssertNil(try evidence(all, signature: Data()).activeAuthenticationSignature)
    }

    func testRequiredFilesMustBeThere() {
        for file in [ChipFile.com, .dg1, .sod] {
            var some = files
            some[file] = nil
            XCTAssertThrowsError(try evidence(some)) { XCTAssertEqual($0 as? ChipEvidence.Invalid, .missing(file)) }
        }
    }

    func testEachFileMustStartWithItsOwnTag() {
        var swapped = files
        swapped[.dg1] = Data([0x77, 0x01, 0x00])
        XCTAssertThrowsError(try evidence(swapped)) { XCTAssertEqual($0 as? ChipEvidence.Invalid, .wrongTag(.dg1)) }
    }

    func testTheChallengeIsEightBytes() {
        XCTAssertThrowsError(try ChipEvidence(
            challenge: Data([1, 2, 3]), files: files, activeAuthenticationSignature: nil,
            accessProtocol: .bac, chipAuthentication: .unsupported)
        ) { XCTAssertEqual($0 as? ChipEvidence.Invalid, .challengeLength) }
    }

    func testAccessProtocolFromThePaceIdentifier() {
        XCTAssertEqual(AccessProtocol.pace(oid: "0.4.0.127.0.7.2.2.4.2.4"), .paceGM)
        XCTAssertEqual(AccessProtocol.pace(oid: "0.4.0.127.0.7.2.2.4.1.2"), .paceGM)
        XCTAssertEqual(AccessProtocol.pace(oid: "0.4.0.127.0.7.2.2.4.4.2"), .paceIM)
        XCTAssertEqual(AccessProtocol.pace(oid: "0.4.0.127.0.7.2.2.4.6.2"), .paceCAM)
        XCTAssertNil(AccessProtocol.pace(oid: "0.4.0.127.0.7.2.2.3.2.4"), "chip authentication, not PACE")
        XCTAssertNil(AccessProtocol.pace(oid: "0.4.0.127.0.7.2.2.4"))
    }
}
