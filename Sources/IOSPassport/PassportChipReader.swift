import Foundation

/// A finished chip read.
public struct ChipRead: Sendable {
    /// What goes to your server. The server's check of it is the result that counts.
    public let evidence: ChipEvidence
    /// The chip's own copy of the photo page's code (DG1), 88 characters for a passport.
    public let chipMrz: String
    /// Whether the files match the hashes in the chip's signed list (SOD). A hint for the screen only.
    public let hashesMatch: Bool
    /// How many touches it took.
    public let attempts: Int
}

#if canImport(CoreNFC) && canImport(NFCPassportReader) && !targetEnvironment(macCatalyst)
import CoreNFC
import NFCPassportReader

/// Reads a passport's chip.
///
/// The chip protocol is NFCPassportReader's (PACE first, BAC as the fallback, then chip authentication and active
/// authentication). This adds what it leaves out: one NFC sheet that keeps trying when the chip is lost, guidance
/// that changes with each try, failures the app can act on, and the evidence the server needs.
public enum PassportChipReader {
    /// The files read: the code (DG1), the two authentication keys (DG14, DG15) when the chip has them, and the
    /// signed list of hashes (SOD). Not the face image (DG2): it is large, slow and not needed.
    static let dataGroups: [DataGroupId] = [.COM, .SOD, .DG1, .DG14, .DG15]

    public static var isAvailable: Bool { NFCTagReaderSession.readingAvailable }

    /// Shows the NFC sheet and reads the chip.
    /// - Parameters:
    ///   - accessKey: `PassportMrz.chipAccessKey`, from the camera scan of the photo page.
    ///   - challenge: your server's one-time challenge, 8 bytes, made fresh for this read.
    public static func read(
        accessKey: String, challenge: Data, policy: ChipRetryPolicy = ChipRetryPolicy()
    ) async -> Result<ChipRead, ChipFailure> {
        guard isAvailable else { return .failure(.unavailable) }
        return await ChipSession(accessKey: accessKey, challenge: challenge, policy: policy).run()
    }

    /// Reads from a tag that is already connected, with no NFC sheet and no retry. For chip simulators.
    public static func read(tag: NFCISO7816Tag, accessKey: String, challenge: Data) async -> Result<ChipRead, ChipFailure> {
        do {
            return .success(try await readOnce(tag: tag, accessKey: accessKey, challenge: challenge, attempt: 1))
        } catch {
            return .failure(classify(error))
        }
    }

    static func readOnce(tag: NFCISO7816Tag, accessKey: String, challenge: Data, attempt: Int) async throws -> ChipRead {
        // A new reader each time: it keeps one read's state.
        let model = try await PassportReader().readPassport(
            tag: tag, accessKey: .mrz(accessKey), tags: dataGroups, aaChallenge: [UInt8](challenge))

        var files: [ChipFile: Data] = [:]
        let ids: [(ChipFile, DataGroupId)] = [(.com, .COM), (.dg1, .DG1), (.dg14, .DG14), (.dg15, .DG15), (.sod, .SOD)]
        for (file, id) in ids {
            if let group = model.getDataGroup(id) { files[file] = Data(group.data) }
        }

        var access = AccessProtocol.bac
        if model.PACEStatus == .success {
            let paceOid = model.cardAccess?.securityInfos.compactMap { ($0 as? PACEInfo)?.getObjectIdentifier() }.first
            access = paceOid.flatMap(AccessProtocol.pace(oid:)) ?? .paceGM
        }

        let chipAuthentication: ChipAuthenticationResult
        switch model.chipAuthenticationStatus {
        case .success: chipAuthentication = .passed
        case .failed: chipAuthentication = .failed
        case .notDone: chipAuthentication = .unsupported
        }

        // Only a signature over the server's own challenge is worth sending.
        let signed = model.activeAuthenticationChallenge == [UInt8](challenge) ? Data(model.activeAuthenticationSignature) : nil

        let evidence = try ChipEvidence(
            challenge: challenge, files: files, activeAuthenticationSignature: signed,
            accessProtocol: access, chipAuthentication: chipAuthentication)
        return ChipRead(
            evidence: evidence, chipMrz: model.passportMRZ, hashesMatch: model.passportDataNotTampered, attempts: attempt)
    }

    static func classify(_ error: Error) -> ChipFailure {
        if let error = error as? ChipFailure { return error }
        if let error = error as? ChipEvidence.Invalid { return .failed("incomplete read: \(error)") }
        if let error = error as? NFCPassportReaderError {
            switch error {
            case .UserCanceled: return .cancelled
            case .NFCNotSupported: return .unavailable
            case .InvalidMRZKey: return .wrongKey
            case .ConnectionError, .NoConnectedTag: return .lostConnection
            case .TimeOutError: return .timedOut
            case .TagNotValid, .MoreThanOneTagFound: return .notAPassport
            case .ResponseError(let message, _, _): return ChipFailure.response(message)
            case .Unknown(let underlying): return classify(underlying)
            default: return .failed(String(describing: error))
            }
        }
        if let error = error as? NFCReaderError {
            switch error.code {
            case .readerSessionInvalidationErrorUserCanceled: return .cancelled
            case .readerSessionInvalidationErrorSessionTimeout: return .timedOut
            case .readerErrorUnsupportedFeature, .readerErrorSecurityViolation: return .unavailable
            case .readerTransceiveErrorTagConnectionLost, .readerTransceiveErrorTagResponseError,
                 .readerTransceiveErrorTagNotConnected, .readerTransceiveErrorRetryExceeded,
                 .readerTransceiveErrorSessionInvalidated:
                return .lostConnection
            default: return .failed(String(describing: error.code))
            }
        }
        return .failed(String(describing: error))
    }
}

/// One NFC sheet, from "hold your phone here" to a result. Owns the session so a lost chip restarts the search
/// instead of closing the sheet.
private final class ChipSession: NSObject, NFCTagReaderSessionDelegate, @unchecked Sendable {
    private let accessKey: String
    private let challenge: Data
    private let policy: ChipRetryPolicy

    private let lock = NSLock()
    private var continuation: CheckedContinuation<Result<ChipRead, ChipFailure>, Never>?
    private var attempt = 0
    private var started = Date()

    init(accessKey: String, challenge: Data, policy: ChipRetryPolicy) {
        self.accessKey = accessKey
        self.challenge = challenge
        self.policy = policy
    }

    func run() async -> Result<ChipRead, ChipFailure> {
        await withCheckedContinuation { continuation in
            guard let session = NFCTagReaderSession(pollingOption: [.iso14443], delegate: self, queue: nil) else {
                continuation.resume(returning: .failure(.unavailable))
                return
            }
            lock.withLock {
                self.continuation = continuation
                self.started = Date()
            }
            session.alertMessage = ChipGuidance.present(attempt: 1)
            session.begin()
        }
    }

    /// Answers once. Later calls (the sheet closing after a result) do nothing.
    private func finish(_ result: Result<ChipRead, ChipFailure>) {
        let pending = lock.withLock { () -> CheckedContinuation<Result<ChipRead, ChipFailure>, Never>? in
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(returning: result)
    }

    func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {}

    func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: Error) {
        finish(.failure(PassportChipReader.classify(error)))
    }

    func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
        guard tags.count == 1, case .iso7816(let passportTag) = tags[0] else {
            session.alertMessage = ChipGuidance.oneDocument
            session.restartPolling()
            return
        }
        let (attempt, started) = lock.withLock { () -> (Int, Date) in
            self.attempt += 1
            return (self.attempt, self.started)
        }
        Task {
            do {
                try await session.connect(to: tags[0])
                session.alertMessage = ChipGuidance.reading
                let read = try await PassportChipReader.readOnce(
                    tag: passportTag, accessKey: accessKey, challenge: challenge, attempt: attempt)
                session.alertMessage = ChipGuidance.done
                finish(.success(read))
                session.invalidate()
            } catch {
                let failure = PassportChipReader.classify(error)
                if policy.shouldRetry(after: failure, attempt: attempt, elapsed: Date().timeIntervalSince(started)) {
                    session.alertMessage = ChipGuidance.present(attempt: attempt + 1)
                    session.restartPolling()
                } else {
                    finish(.failure(failure))
                    session.invalidate(errorMessage: failure.message)
                }
            }
        }
    }
}
#endif
