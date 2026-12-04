import XCTest
@testable import IOSPassport

/// ICAO 9303-4 Appendix B specimen: Anna Maria Eriksson of Utopia.
final class MrzTests: XCTestCase {
    private let line1 = "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<"
    private let line2 = "L898902C36UTO7408122F1204159ZE184226B<<<<<10"

    private func read(_ lines: [String]) -> PassportMrz? {
        if case .ok(let mrz) = MrzRules.parse(lines: lines) { return mrz }
        return nil
    }

    func testTheSpecimenReads() throws {
        let mrz = try XCTUnwrap(read(["PASSPORT", line1, line2]))
        XCTAssertEqual(mrz.documentNumber, "L898902C3")
        XCTAssertEqual(mrz.surname, "ERIKSSON")
        XCTAssertEqual(mrz.givenNames, "ANNA MARIA")
        XCTAssertEqual(mrz.nationality, "UTO")
        XCTAssertEqual(mrz.dateOfBirth, "1974-08-12")
        XCTAssertEqual(mrz.expiry, "2012-04-15")
        XCTAssertEqual(mrz.chipAccessKey, "L898902C3674081221204159")
    }

    func testAWrongDigitIsCaught() {
        let wrong = line2.replacingOccurrences(of: "7408122", with: "7408132")
        XCTAssertEqual(MrzRules.parse(lines: [line1, wrong]), .checkDigit(field: "dateOfBirth"))
    }

    func testLettersReadForDigitsAreFixedWhereOnlyDigitsCanBe() throws {
        // 7408122 read as 74O8I22.
        let misread = line2.replacingOccurrences(of: "7408122", with: "74O8I22")
        XCTAssertEqual(try XCTUnwrap(read([line1, misread])).dateOfBirth, "1974-08-12")
    }

    func testSpacesAndGuillemetsFromTextRecognition() throws {
        let spaced = "P<UTOERIKSSON«ANNA<MARIA<<<<<<<<<<<<<<<<<<<"
        XCTAssertEqual(try XCTUnwrap(read([spaced, "L898902C36UTO7408122F1204159 ZE184226B<<<<<10"])).surname, "ERIKSSON")
    }

    func testNothingLikeACodeIsNotFound() {
        XCTAssertEqual(MrzRules.parse(lines: ["Commonwealth Bank", "Statement of account"]), .notFound)
    }

    func testConsensusWaitsForFramesToAgree() throws {
        let mrz = try XCTUnwrap(read([line1, line2]))
        var consensus = MrzConsensus(required: 3)
        XCTAssertNil(consensus.add(mrz))
        XCTAssertNil(consensus.add(mrz))
        XCTAssertEqual(consensus.add(mrz), mrz)
    }

    func testConsensusTakesTheNameMostFramesGave() throws {
        let right = try XCTUnwrap(read([line1, line2]))
        // One frame misreads a letter of the name, which no check digit covers. Same passport, same key.
        let wrong = try XCTUnwrap(read([line1.replacingOccurrences(of: "ERIKSSON", with: "ERIKSS0N"), line2]))
        XCTAssertNotEqual(wrong, right)
        XCTAssertEqual(wrong.chipAccessKey, right.chipAccessKey)
        var consensus = MrzConsensus(required: 3)
        XCTAssertNil(consensus.add(wrong))
        XCTAssertNil(consensus.add(right))
        XCTAssertEqual(consensus.add(right), right)
    }

    func testAnotherPassportStartsItsOwnCount() throws {
        let first = try XCTUnwrap(read([line1, line2]))
        var consensus = MrzConsensus(required: 2)
        XCTAssertNil(consensus.add(first))
        // A second, valid code: another number, with its own check digit and the composite that follows from it.
        let number = "L898902C4" + String(MrzRules.checkDigit("L898902C4"))
        let rest = "1204159ZE184226B<<<<<1"
        let composite = MrzRules.checkDigit(number + "7408122" + rest)
        let other = try XCTUnwrap(read([line1, number + "UTO7408122F" + rest + String(composite)]))
        XCTAssertNil(consensus.add(other))
        XCTAssertEqual(consensus.add(first), first)
    }
}
