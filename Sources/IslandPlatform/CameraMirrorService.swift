import AVFoundation
import Foundation

/// Session configuration and blocking start/stop calls are confined to a serial queue.
private final class CameraSessionWorker: @unchecked Sendable {
    let session = AVCaptureSession()
    let queue = DispatchQueue(label: "dev.notchisland.camera")
    func setRunning(_ running: Bool, completion: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            if running && session.inputs.isEmpty {
                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
                        ?? AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified).devices.first,
                      let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
                    completion(false)
                    return
                }
                session.beginConfiguration()
                if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
                session.addInput(input)
                session.commitConfiguration()
            }
            if running != session.isRunning {
                if running { session.startRunning() }
                else { session.stopRunning() }
            }
            completion(session.isRunning)
        }
    }
}

@MainActor @Observable
public final class CameraMirrorService {
    public enum Authorization { case notDetermined, denied, authorized }
    public private(set) var authorization: Authorization = .notDetermined
    public private(set) var isRunning = false
    @ObservationIgnored private let worker = CameraSessionWorker()
    @ObservationIgnored public lazy var previewLayer: AVCaptureVideoPreviewLayer = {
        let layer = AVCaptureVideoPreviewLayer(session: worker.session)
        layer.videoGravity = .resizeAspectFill
        return layer
    }()
    @ObservationIgnored public private(set) var mirrorVisible = false
    @ObservationIgnored private var requestedRunning = false
    @ObservationIgnored private var generation = 0

    @ObservationIgnored private let authorizationStatus: () -> Authorization
    @ObservationIgnored private let accessRequest: () async -> Void

    public convenience init() {
        self.init(authorizationStatus: {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: .authorized
            case .notDetermined: .notDetermined
            default: .denied
            }
        }, accessRequest: {
            guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil else { return }
            _ = await AVCaptureDevice.requestAccess(for: .video)
        })
    }

    init(authorizationStatus: @escaping () -> Authorization, accessRequest: @escaping () async -> Void) {
        self.authorizationStatus = authorizationStatus
        self.accessRequest = accessRequest
        refreshAuthorization()
    }
    private func refreshAuthorization() {
        authorization = authorizationStatus()
    }
    public func requestAccess() async {
        if authorization == .notDetermined { await accessRequest() }
        refreshAuthorization()
        setRunning(mirrorVisible && authorization == .authorized)
    }
    public func setMirrorVisible(_ visible: Bool) {
        mirrorVisible = visible
        refreshAuthorization()
        setRunning(visible && authorization == .authorized)
    }
    public func start() { setMirrorVisible(true) }
    public func stop() { setMirrorVisible(false) }
    private func setRunning(_ running: Bool) {
        guard requestedRunning != running else { return }
        requestedRunning = running
        generation += 1
        let current = generation
        // Create the layer on the main actor before the session is configured.
        _ = previewLayer
        worker.setRunning(running) { [weak self] actual in
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                self.isRunning = actual
                self.requestedRunning = actual
                if actual, let connection = self.previewLayer.connection, connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = true
                }
            }
        }
    }
}
