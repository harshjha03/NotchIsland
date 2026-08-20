import AVFoundation
import AppKit

/// Camera mirror. LAZY PERMISSION: nothing touches the camera until the
/// user clicks the Mirror circle; the first click triggers the one-time
/// camera consent prompt. Stopping tears the session down completely.
@MainActor
final class CameraService: ObservableObject {
    @Published var isRunning = false
    @Published var denied = false

    let session = AVCaptureSession()

    func toggle() {
        isRunning ? stop() : start()
    }

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            begin()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                Task { @MainActor [weak self] in
                    granted ? self?.begin() : (self?.denied = true)
                }
            }
        default:
            denied = true
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        nonisolated(unsafe) let session = session
        DispatchQueue.global().async { session.stopRunning() }
    }

    private func begin() {
        denied = false
        if session.inputs.isEmpty {
            guard let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input)
            else { return }
            session.sessionPreset = .medium
            session.addInput(input)
        }
        // startRunning blocks; keep it off the main thread.
        nonisolated(unsafe) let session = session
        DispatchQueue.global().async { session.startRunning() }
        isRunning = true
    }
}
