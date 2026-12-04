import Foundation

/// Why a chip read ended without a result, in terms the app can act on.
public enum ChipFailure: Error, Equatable, Sendable {
    /// The person closed the NFC sheet.
    case cancelled
    /// This device cannot read chips, or the app is not allowed to.
    case unavailable
    /// The chip refused the code from the photo page: the code was misread, or it is another passport.
    case wrongKey
    /// The chip stopped answering part-way: the phone or the passport moved.
    case lostConnection
    /// iOS closed the NFC sheet (it allows 60 seconds).
    case timedOut
    /// Something answered, but not one passport chip: a bank card, or two documents at once.
    case notAPassport
    /// Anything else, with the reader's own words for the log. Never shown to the person.
    case failed(String)

    /// What to tell the person. Plain words, one thing to try.
    public var message: String {
        switch self {
        case .cancelled:
            return "Chip read stopped."
        case .unavailable:
            return "This device can't read passport chips."
        case .wrongKey:
            return "The chip didn't accept the code from your passport. Scan the photo page again, then retry."
        case .lostConnection:
            return "We lost the chip. Hold the phone still against the passport for a few seconds and try again."
        case .timedOut:
            return "That took too long. Try again and keep the phone still against the passport."
        case .notAPassport:
            return "That isn't a passport chip. Hold the phone against your passport only."
        case .failed:
            return "We couldn't read the chip."
        }
    }

    /// The reader's status messages that mean the chip went quiet, not that it said no
    /// (NFCPassportReader's TagReader, from ISO 7816-4 status words and CoreNFC transceive errors).
    static let lostConnectionMessages: Set<String> = [
        "Tag connection lost", "Session invalidated", "Tag response error / no response",
    ]

    static func response(_ message: String) -> ChipFailure {
        lostConnectionMessages.contains(message) ? .lostConnection : .failed(message)
    }
}

/// When to try again without asking: inside the same NFC sheet, the moment the chip is found again.
///
/// Most failed reads are the phone sliding off the chip, and a second touch reads fine. A refused code or a closed
/// sheet is never retried. iOS ends an NFC sheet after 60 seconds, so no new attempt starts late in it.
public struct ChipRetryPolicy: Equatable, Sendable {
    public var maxAttempts: Int
    public var retryWindow: TimeInterval

    public init(maxAttempts: Int = 3, retryWindow: TimeInterval = 40) {
        self.maxAttempts = maxAttempts
        self.retryWindow = retryWindow
    }

    public func shouldRetry(after failure: ChipFailure, attempt: Int, elapsed: TimeInterval) -> Bool {
        guard attempt < maxAttempts, elapsed < retryWindow else { return false }
        switch failure {
        case .lostConnection, .failed, .notAPassport: return true
        case .cancelled, .unavailable, .wrongKey, .timedOut: return false
        }
    }
}

/// The words on the NFC sheet. An iPhone's chip reader is at its top edge; where the chip sits in the passport
/// differs by country (front cover, back cover or the photo page), so each new attempt suggests the next place.
public enum ChipGuidance {
    public static func present(attempt: Int) -> String {
        switch attempt {
        case ...1:
            return "Close your passport and hold the top of your iPhone flat against the front cover. Keep still."
        case 2:
            return "Lost the chip. Turn the passport over and hold the top of your iPhone against the back cover."
        default:
            return "Still looking. Open the passport to the photo page and rest the top of your iPhone on it. A thick phone case can block the chip."
        }
    }

    public static let reading = "Chip found. Keep holding still."
    public static let done = "Chip read."
    public static let oneDocument = "Hold the phone against your passport only, away from cards."
}
