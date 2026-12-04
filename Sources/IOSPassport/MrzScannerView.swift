#if canImport(UIKit) && canImport(AVFoundation) && canImport(Vision) && !os(macOS)
import AVFoundation
import SwiftUI
import UIKit
import Vision

/// A live camera view that reads the two-line code on a passport's photo page.
///
/// Every frame is read on the phone with Apple's Vision text recognition and checked with the code's own check
/// digits (`MrzRules`). The scan ends when several frames agree (`MrzConsensus`). No frame is stored or sent.
/// The app needs NSCameraUsageDescription.
public struct MrzScannerView: UIViewControllerRepresentable {
    private let onRead: (PassportMrz) -> Void
    private let onUnavailable: () -> Void

    /// - Parameters:
    ///   - onRead: called once, on the main thread, with the agreed reading.
    ///   - onUnavailable: called on the main thread when there is no camera or the person said no to it.
    public init(onRead: @escaping (PassportMrz) -> Void, onUnavailable: @escaping () -> Void = {}) {
        self.onRead = onRead
        self.onUnavailable = onUnavailable
    }

    public func makeUIViewController(context: Context) -> UIViewController {
        MrzScannerController(onRead: onRead, onUnavailable: onUnavailable)
    }

    public func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

final class MrzScannerController: UIViewController, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let onRead: (PassportMrz) -> Void
    private let onUnavailable: () -> Void

    private let session = AVCaptureSession()
    private let preview = AVCaptureVideoPreviewLayer()
    /// Camera set-up, frames and text recognition all run here, one frame at a time.
    private let queue = DispatchQueue(label: "ios-passport.mrz-scanner")
    // Touched on `queue` only.
    private var consensus = MrzConsensus()
    private var finished = false
    private var configured = false

    init(onRead: @escaping (PassportMrz) -> Void, onUnavailable: @escaping () -> Void) {
        self.onRead = onRead
        self.onUnavailable = onUnavailable
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        preview.session = session
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
            guard let self else { return }
            guard allowed else {
                DispatchQueue.main.async { self.onUnavailable() }
                return
            }
            self.queue.async { self.start() }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        queue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func start() {
        if !configured {
            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input)
            else {
                DispatchQueue.main.async { self.onUnavailable() }
                return
            }
            session.beginConfiguration()
            session.sessionPreset = .hd1920x1080
            session.addInput(input)
            let output = AVCaptureVideoDataOutput()
            // Recognition is slower than the camera: frames that arrive meanwhile are dropped, never queued.
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(output) { session.addOutput(output) }
            // Upright frames for a phone held upright, so the text reads left to right.
            if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
            if let connection = preview.connection, connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
            session.commitConfiguration()
            // The code is small print: keep focusing as the passport moves.
            if (try? camera.lockForConfiguration()) != nil {
                if camera.isFocusModeSupported(.continuousAutoFocus) { camera.focusMode = .continuousAutoFocus }
                if camera.isAutoFocusRangeRestrictionSupported { camera.autoFocusRangeRestriction = .near }
                camera.unlockForConfiguration()
            }
            configured = true
        }
        if !finished, !session.isRunning { session.startRunning() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !finished, let frame = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // The code is not words: language correction would "fix" it.
        request.usesLanguageCorrection = false
        guard (try? VNImageRequestHandler(cvPixelBuffer: frame, orientation: .up).perform([request])) != nil,
              let observations = request.results
        else { return }
        // Top to bottom (Vision's origin is the bottom left), as MrzRules expects.
        let lines = observations
            .sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            .compactMap { $0.topCandidates(1).first?.string }
        guard case .ok(let reading) = MrzRules.parse(lines: lines), let agreed = consensus.add(reading) else { return }
        finished = true
        session.stopRunning()
        DispatchQueue.main.async { self.onRead(agreed) }
    }
}
#endif
