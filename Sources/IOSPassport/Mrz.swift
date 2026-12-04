import Foundation

/// A passport's machine-readable zone, read and checked on the phone.
public struct PassportMrz: Equatable, Sendable {
    /// The 9-character number field as printed, fillers (<) included: the chip's access key needs it exactly.
    public let documentNumberField: String
    public let documentNumber: String
    public let surname: String
    public let givenNames: String
    public let nationality: String
    /// YYMMDD, as printed, for the chip's access key.
    public let birthField: String
    public let expiryField: String
    /// YYYY-MM-DD
    public let dateOfBirth: String
    public let expiry: String

    /// What unlocks the passport's chip (ICAO 9303-11 BAC/PACE): number, birth date and expiry, each with its digit.
    public var chipAccessKey: String {
        documentNumberField + String(MrzRules.checkDigit(documentNumberField))
            + birthField + String(MrzRules.checkDigit(birthField))
            + expiryField + String(MrzRules.checkDigit(expiryField))
    }

    public var displayName: String {
        func title(_ value: String) -> String { value.lowercased().capitalized }
        return [title(givenNames), title(surname)].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// ICAO 9303 TD3 rules: the two 44-character lines of a passport's photo page and their check digits.
public enum MrzRules {
    public enum Outcome: Equatable {
        case ok(PassportMrz)
        case notFound
        case checkDigit(field: String)
    }

    private static let weights = [7, 3, 1]

    private static func value(_ char: Character) -> Int {
        if char == "<" { return 0 }
        if let digit = char.wholeNumberValue, char.isASCII { return digit }
        if let ascii = char.asciiValue, ascii >= 65, ascii <= 90 { return Int(ascii) - 55 }
        return -1
    }

    /// The check digit of a field, or -1 when it holds a character the code never uses.
    public static func checkDigit(_ field: String) -> Int {
        var total = 0
        for (index, char) in field.enumerated() {
            let v = value(char)
            if v < 0 { return -1 }
            total += v * weights[index % 3]
        }
        return total % 10
    }

    private static func checks(_ field: String, _ digit: Character) -> Bool {
        guard let d = digit.wholeNumberValue, digit.isASCII else { return false }
        return checkDigit(field) == d
    }

    private static func date(_ yymmdd: String, expiry: Bool, today: Date) -> String? {
        guard yymmdd.count == 6, yymmdd.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let yy = Int(yymmdd.prefix(2))!, mm = Int(yymmdd.dropFirst(2).prefix(2))!, dd = Int(yymmdd.suffix(2))!
        guard (1...12).contains(mm), (1...31).contains(dd) else { return nil }
        let thisYear = Calendar(identifier: .gregorian).component(.year, from: today) % 100
        let century = expiry ? 2000 : (yy > thisYear ? 1900 : 2000)
        return String(format: "%04d-%02d-%02d", century + yy, mm, dd)
    }

    /// Text recognition tends to drop or add a few `<` fillers. They carry nothing, so the lines are re-laid to 44
    /// characters by structure, never by changing a letter or a digit. The check digits decide.
    private static func relayLine1(_ line: String) -> String {
        String((line + String(repeating: "<", count: 44)).prefix(44))
    }

    private static func relayLine2(_ line: String) -> String {
        if line.count == 44 || line.count < 30 { return line }
        let chars = Array(line)
        let head = String(chars[0..<28])
        let composite = String(chars[chars.count - 1])
        var personal = String(chars[28..<(chars.count - 1)])
        // A digit right after fillers is the personal number's check digit: keep it at its place (42), and re-lay
        // only the fillers before it.
        if personal.count >= 2, let last = personal.last, last.isASCII, last.isNumber,
           personal.dropLast().last == "<" {
            var body = String(personal.dropLast())
            while body.hasSuffix("<") { body.removeLast() }
            return head + String((body + String(repeating: "<", count: 14)).prefix(14)) + String(last) + composite
        }
        while personal.hasSuffix("<") { personal.removeLast() }
        let optional = personal.count > 14
            ? String(personal.prefix(15))
            : String((personal + String(repeating: "<", count: 15)).prefix(15))
        return head + optional + composite
    }

    /// Letters text recognition mistakes for digits, fixed only where the code allows digits alone (dates and check
    /// digits). A wrong fix fails its check digit, so nothing wrong gets through.
    private static func digitsOnly(_ line: String) -> String {
        let swaps: [Character: Character] = ["O": "0", "Q": "0", "D": "0", "I": "1", "L": "1", "Z": "2", "S": "5", "B": "8", "G": "6"]
        var chars = Array(line)
        let numeric = [9] + Array(13...19) + Array(21...27) + [43]
        for index in numeric where index < chars.count {
            if let swap = swaps[chars[index]] { chars[index] = swap }
        }
        return String(chars)
    }

    public static func clean(_ raw: String) -> String {
        raw.uppercased()
            // A pair of fillers often reads as a guillemet.
            .replacingOccurrences(of: "«", with: "<<")
            .replacingOccurrences(of: "‹", with: "<")
            .filter { !$0.isWhitespace }
    }

    /// Every pair of lines that could be the two TD3 lines, top to bottom: a line starting with P and the one under
    /// it. A long header line can also start with P, and line 2 itself can (passport numbers like PA1234567), so
    /// each pair is tried, not just the first.
    public static func candidatePairs(_ lines: [String]) -> [(String, String)] {
        let candidates = lines.map(clean).filter { $0.count >= 30 && $0.count <= 50 }
        guard candidates.count >= 2 else { return [] }
        return (0..<(candidates.count - 1)).filter { candidates[$0].hasPrefix("P") }.map {
            (relayLine1(candidates[$0]), digitsOnly(relayLine2(candidates[$0 + 1])))
        }
    }

    /// The first pair that reads and adds up; else a pair that had the shape but failed a check digit; else not found.
    public static func parse(lines: [String], today: Date = Date()) -> Outcome {
        var best = Outcome.notFound
        for (line1, line2) in candidatePairs(lines) {
            let outcome = parsePair(line1, line2, today: today)
            if case .ok = outcome { return outcome }
            if case .checkDigit = outcome, best == .notFound { best = outcome }
        }
        return best
    }

    private static func parsePair(_ line1: String, _ line2: String, today: Date) -> Outcome {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789<")
        guard line1.count == 44, line2.count == 44,
              line1.unicodeScalars.allSatisfy(allowed.contains), line2.unicodeScalars.allSatisfy(allowed.contains)
        else { return .notFound }
        let l2 = Array(line2)
        func slice(_ a: Int, _ b: Int) -> String { String(l2[a..<b]) }
        let number = slice(0, 9), birth = slice(13, 19), expiry = slice(21, 27), personal = slice(28, 42)
        guard checks(number, l2[9]) else { return .checkDigit(field: "documentNumber") }
        guard checks(birth, l2[19]) else { return .checkDigit(field: "dateOfBirth") }
        guard checks(expiry, l2[27]) else { return .checkDigit(field: "expiry") }
        if l2[42] != "<", !checks(personal, l2[42]) { return .checkDigit(field: "personalNumber") }
        let composite = slice(0, 10) + slice(13, 20) + slice(21, 43)
        guard checks(composite, l2[43]) else { return .checkDigit(field: "composite") }

        let names = String(Array(line1)[5...]).components(separatedBy: "<<")
        func words(_ raw: String) -> String { raw.split(separator: "<").joined(separator: " ") }
        guard let dob = date(birth, expiry: false, today: today), let exp = date(expiry, expiry: true, today: today)
        else { return .notFound }
        return .ok(PassportMrz(
            documentNumberField: number,
            documentNumber: number.replacingOccurrences(of: "<", with: ""),
            surname: words(names.first ?? ""),
            givenNames: words(names.count > 1 ? names[1] : ""),
            nationality: slice(10, 13).replacingOccurrences(of: "<", with: ""),
            birthField: birth, expiryField: expiry, dateOfBirth: dob, expiry: exp))
    }
}
