import Foundation

/// One file read from the chip, with the first byte every copy of it starts with (ICAO 9303-10, 4.6 and 4.7).
public enum ChipFile: String, CaseIterable, Sendable {
    case com, dg1, dg14, dg15, sod

    var tag: UInt8 {
        switch self {
        case .com: return 0x60
        case .dg1: return 0x61
        case .dg14: return 0x6E
        case .dg15: return 0x6F
        case .sod: return 0x77
        }
    }

    /// Every chip has these. DG14 and DG15 depend on what the issuing country chose.
    var required: Bool { self == .com || self == .dg1 || self == .sod }
}

/// What the chip said, exactly as read, for your server to verify.
///
/// The phone's own opinion is never the proof. So the files go up byte for byte, tag included, and nothing parsed
/// from them does. The face image (DG2) is never read and never sent. Your server should:
/// - run passive authentication: check the SOD's signature up to the issuing country's certificate, from a CSCA
///   master list (ICAO 9303-11, 5.1);
/// - check that the hash of each file matches the hash the SOD lists for it;
/// - when there is a signature, verify it over its own one-time challenge with the key in DG15 (active
///   authentication, ICAO 9303-11, 6.1). A copied chip has no private key, so it fails here.
///
/// As JSON (`jsonData()`): `challenge`, `files` (`com`, `dg1`, `dg14`, `dg15`, `sod`), `activeAuthentication`
/// (`signature`, or null), `accessProtocol`, `chipAuthentication` and `reader` (`library`, `version`). Bytes are
/// base64; a file the chip does not have is null, not left out.
public struct ChipEvidence: Equatable, Sendable, Encodable {
    public enum Invalid: Error, Equatable {
        case missing(ChipFile)
        case wrongTag(ChipFile)
        case challengeLength
    }

    /// The server's one-time challenge (8 bytes), which the chip signed when it supports active authentication.
    public let challenge: Data
    public let files: [ChipFile: Data]
    /// The chip's signature over `challenge` (ICAO 9303-11, 6.1). Nil when the chip has no DG15 key.
    public let activeAuthenticationSignature: Data?
    public let accessProtocol: AccessProtocol
    public let chipAuthentication: ChipAuthenticationResult

    public static let library = "ios-passport"
    public static let version = "0.1.0"

    public init(
        challenge: Data, files: [ChipFile: Data], activeAuthenticationSignature: Data?,
        accessProtocol: AccessProtocol, chipAuthentication: ChipAuthenticationResult
    ) throws {
        guard challenge.count == 8 else { throw Invalid.challengeLength }
        for file in ChipFile.allCases {
            guard let data = files[file], !data.isEmpty else {
                if file.required { throw Invalid.missing(file) }
                continue
            }
            guard data.first == file.tag else { throw Invalid.wrongTag(file) }
        }
        self.challenge = challenge
        self.files = files.filter { !$0.value.isEmpty }
        // A signature proves nothing without the key it is checked against, which the SOD covers through DG15.
        let signed = activeAuthenticationSignature.flatMap { $0.isEmpty ? nil : $0 }
        self.activeAuthenticationSignature = self.files[.dg15] == nil ? nil : signed
        self.accessProtocol = accessProtocol
        self.chipAuthentication = chipAuthentication
    }

    /// The evidence as JSON with sorted keys, ready to send to your server.
    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    private enum Key: String, CodingKey {
        case challenge, files, activeAuthentication, accessProtocol, chipAuthentication, reader
    }
    private enum SignatureKey: String, CodingKey { case signature }
    private enum ReaderKey: String, CodingKey { case library, version }
    private struct FileKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(_ file: ChipFile) { stringValue = file.rawValue }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public func encode(to encoder: Encoder) throws {
        var body = encoder.container(keyedBy: Key.self)
        try body.encode(challenge, forKey: .challenge)
        var sent = body.nestedContainer(keyedBy: FileKey.self, forKey: .files)
        for file in ChipFile.allCases {
            if let data = files[file] {
                try sent.encode(data, forKey: FileKey(file))
            } else {
                try sent.encodeNil(forKey: FileKey(file))
            }
        }
        if let signature = activeAuthenticationSignature {
            var active = body.nestedContainer(keyedBy: SignatureKey.self, forKey: .activeAuthentication)
            try active.encode(signature, forKey: .signature)
        } else {
            try body.encodeNil(forKey: .activeAuthentication)
        }
        try body.encode(accessProtocol, forKey: .accessProtocol)
        try body.encode(chipAuthentication, forKey: .chipAuthentication)
        var reader = body.nestedContainer(keyedBy: ReaderKey.self, forKey: .reader)
        try reader.encode(ChipEvidence.library, forKey: .library)
        try reader.encode(ChipEvidence.version, forKey: .version)
    }
}
