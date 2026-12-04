import Foundation

/// How the chip was unlocked (ICAO 9303-11, 4.3 and 4.4). The raw values are what goes in the evidence.
public enum AccessProtocol: String, Codable, Equatable, Sendable {
    case paceGM = "PACE-GM"
    case paceIM = "PACE-IM"
    case paceCAM = "PACE-CAM"
    case bac = "BAC"

    /// The PACE mapping named by a PACEInfo protocol identifier (id-PACE-*, BSI TR-03110-3 A.1.1.1), such as
    /// 0.4.0.127.0.7.2.2.4.2.4 (ECDH, generic mapping, AES-256). Nil when it is not a PACE identifier.
    public static func pace(oid: String) -> AccessProtocol? {
        let prefix = "0.4.0.127.0.7.2.2.4."
        guard oid.hasPrefix(prefix), let mapping = oid.dropFirst(prefix.count).split(separator: ".").first else {
            return nil
        }
        switch mapping {
        case "1", "2": return .paceGM
        case "3", "4": return .paceIM
        case "6": return .paceCAM
        default: return nil
        }
    }
}

/// Chip authentication (ICAO 9303-11, 6.2) as the phone saw it. A hint only: the server cannot re-check it.
public enum ChipAuthenticationResult: String, Codable, Equatable, Sendable {
    case passed, failed, unsupported
}
