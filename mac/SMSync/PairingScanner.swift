import SwiftUI
import AVFoundation
import Vision

/// Owns only an explicitly requested scan. Late permission/frame results cannot fill a later form.
@MainActor
final class PairingScanner: ObservableObject {
    @Published private(set) var scanning = false
    @Published private(set) var message: String?
    private let worker = PairingCameraWorker()
    private var revision = UUID()
    var session: AVCaptureSession { worker.session }

    func start(receive: @escaping (String) -> Void) {
        stop()
        guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil else {
            message = "Camera scanning requires the SMSync app bundle. You can paste or enter the code instead."
            return
        }
        let ticket = revision
        scanning = true
        message = "Hold your phone’s QR code in front of the camera."
        let authorized: (Bool) -> Void = { [weak self] allowed in
            Task { @MainActor in
                guard let self, self.revision == ticket, self.scanning else { return }
                guard allowed else {
                    self.stop()
                    self.message = "Camera access is unavailable. Allow SMSync in System Settings → Privacy & Security → Camera, or paste the code."
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
                    guard let self, self.revision == ticket, self.scanning else { return }
                    self.stop()
                    self.message = "No pairing code was read. Show an active QR code on your phone and try again, or paste the complete code."
                }
                self.worker.start { [weak self] result in
                    Task { @MainActor in
                        guard let self, self.revision == ticket, self.scanning else { return }
                        switch result {
                        case .success(let code):
                            self.stop()
                            self.message = "Code scanned. Choose Pair to verify the phone."
                            receive(code)
                        case .failure:
                            self.stop()
                            self.message = "Could not use the camera. Close other camera apps and try again, or paste the code."
                        }
                    }
                }
            }
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: authorized(true)
        case .notDetermined: AVCaptureDevice.requestAccess(for: .video, completionHandler: authorized)
        default: authorized(false)
        }
    }

    func stop() {
        revision = UUID()
        scanning = false
        message = nil
        worker.stop()
    }
    deinit { worker.stop() }
}

/// Configuration, capture, and decoding share one serial queue. No images leave memory.
private final class PairingCameraWorker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.smsync.pairing-camera", qos: .userInitiated)
    private var receive: ((Result<String, Error>) -> Void)?
    private var lastFrame = ProcessInfo.processInfo.systemUptime
    private enum Failure: Error { case unavailable }

    func start(receive: @escaping (Result<String, Error>) -> Void) {
        queue.async { [self] in
            stopOnQueue()
            do {
                guard let camera = AVCaptureDevice.default(for: .video) else { throw Failure.unavailable }
                let input = try AVCaptureDeviceInput(device: camera)
                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(self, queue: queue)
                session.beginConfiguration()
                session.sessionPreset = .medium
                let supported = session.canAddInput(input) && session.canAddOutput(output)
                if supported { session.addInput(input); session.addOutput(output) }
                session.commitConfiguration()
                guard supported else { throw Failure.unavailable }
                self.receive = receive
                session.startRunning()
                guard session.isRunning else { throw Failure.unavailable }
            } catch {
                stopOnQueue()
                receive(.failure(error))
            }
        }
    }

    func stop() { queue.async { [self] in stopOnQueue() } }
    private func stopOnQueue() {
        receive = nil
        session.stopRunning()
        session.beginConfiguration()
        session.inputs.forEach { session.removeInput($0) }
        session.outputs.forEach { session.removeOutput($0) }
        session.commitConfiguration()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let receive, ProcessInfo.processInfo.systemUptime - lastFrame >= 0.25,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = ProcessInfo.processInfo.systemUptime
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        do {
            try VNImageRequestHandler(cvPixelBuffer: buffer).perform([request])
            let codes = Set((request.results ?? []).compactMap { observation -> String? in
                guard let value = observation.payloadStringValue, value.utf8.count <= 512,
                      (try? PairingCode(value)) != nil else { return nil }
                return value
            })
            // Ambiguous frames never choose a phone on the user's behalf.
            guard codes.count == 1, let code = codes.first else { return }
            stopOnQueue()
            receive(.success(code))
        } catch {
            stopOnQueue()
            receive(.failure(error))
        }
    }
}

struct PairingCameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    func makeNSView(context: Context) -> CameraView { CameraView(session: session) }
    func updateNSView(_ nsView: CameraView, context: Context) {}
    static func dismantleNSView(_ nsView: CameraView, coordinator: ()) { nsView.preview.session = nil }

    final class CameraView: NSView {
        let preview: AVCaptureVideoPreviewLayer
        init(session: AVCaptureSession) {
            preview = AVCaptureVideoPreviewLayer(session: session)
            super.init(frame: .zero)
            wantsLayer = true
            preview.videoGravity = .resizeAspect
            layer?.addSublayer(preview)
        }
        required init?(coder: NSCoder) { nil }
        override func layout() { super.layout(); preview.frame = bounds }
    }
}
