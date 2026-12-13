import AVFoundation
import Foundation

/// Session configuration and blocking start/stop calls are confined to a serial queue.
final class CameraSessionWorker: @unchecked Sendable {
    struct Operations: Sendable {
        let configure: @Sendable () -> Bool
        let isRunning: @Sendable () -> Bool
        let start: @Sendable () -> Void
        let stop: @Sendable () -> Void
    }

    let session = AVCaptureSession()
    let queue: DispatchQueue
    private let operations: Operations?
    private let lock = NSLock()
    private var desiredRunning = false
    private var generation = 0
    private var configuredDeviceUID: String?

    init(queue: DispatchQueue = DispatchQueue(label: "dev.notchisland.camera"), operations: Operations? = nil) {
        self.queue = queue
        self.operations = operations
    }

    private func isCurrent(_ generation: Int, running: Bool) -> Bool {
        lock.withLock { self.generation == generation && desiredRunning == running }
    }

    func preferredDeviceUID() -> String? {
        if let configured = lock.withLock({ configuredDeviceUID }) { return configured }
        guard operations == nil else { return nil }
        return (AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
                ?? AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified).devices.first)?.uniqueID
    }

    private func configure(deviceUID: String?) -> Bool {
        if let operations { return operations.configure() }
        guard session.inputs.isEmpty else { return true }
        guard let deviceUID, let device = AVCaptureDevice(uniqueID: deviceUID),
              let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return false }
        session.beginConfiguration()
        if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
        session.addInput(input)
        session.commitConfiguration()
        lock.withLock { configuredDeviceUID = deviceUID }
        return true
    }

    private var isRunning: Bool { operations?.isRunning() ?? session.isRunning }
    private func startRunning() {
        if let operations { operations.start() } else { session.startRunning() }
    }
    private func stopRunning() {
        if let operations { operations.stop() } else { session.stopRunning() }
    }

    func setRunning(_ running: Bool, generation: Int, deviceUID: String?, completion: @escaping @Sendable (Bool) -> Void) {
        lock.withLock {
            desiredRunning = running
            self.generation = generation
        }
        queue.async { [self] in
            guard isCurrent(generation, running: running) else { return }
            if running {
                guard configure(deviceUID: deviceUID) else { completion(false); return }
                if !isRunning {
                    // Configuration can block while a collapse supersedes this request.
                    guard isCurrent(generation, running: true) else { return }
                    startRunning()
                }
                if !isCurrent(generation, running: true), isRunning { stopRunning() }
            } else if isRunning {
                stopRunning()
            }
            completion(isRunning)
        }
    }
}

@MainActor @Observable
public final class CameraMirrorService {
    public enum Authorization { case notDetermined, denied, authorized }
    public private(set) var authorization: Authorization = .notDetermined
    public private(set) var isRunning = false
    @ObservationIgnored private let worker: CameraSessionWorker
    @ObservationIgnored public lazy var previewLayer: AVCaptureVideoPreviewLayer = {
        let layer = AVCaptureVideoPreviewLayer(session: worker.session)
        layer.videoGravity = .resizeAspectFill
        return layer
    }()
    /// One layer per preview on screen, all fed by the same session: a layer can only have one parent, so a shared
    /// one went blank on the other display when Mirror was open on two (Codex 0.9.0 sweep #13).
    @ObservationIgnored private let hostLayers = NSHashTable<AVCaptureVideoPreviewLayer>.weakObjects()
    public func makePreviewLayer() -> AVCaptureVideoPreviewLayer {
        let layer = AVCaptureVideoPreviewLayer(session: worker.session)
        layer.videoGravity = .resizeAspectFill
        hostLayers.add(layer)
        mirror(layer)
        return layer
    }
    /// Shown as in a mirror. A layer's connection exists only once the session runs, so this is applied again then.
    public func mirror(_ layer: AVCaptureVideoPreviewLayer) {
        guard isRunning, let connection = layer.connection, connection.isVideoMirroringSupported else { return }
        if connection.automaticallyAdjustsVideoMirroring { connection.automaticallyAdjustsVideoMirroring = false }
        if !connection.isVideoMirrored { connection.isVideoMirrored = true }
    }
    @ObservationIgnored public private(set) var mirrorVisible = false
    @ObservationIgnored public var onCaptureStateChanged: ((Bool, String?) -> Void)?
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

    init(authorizationStatus: @escaping () -> Authorization, accessRequest: @escaping () async -> Void, worker: CameraSessionWorker = CameraSessionWorker()) {
        self.worker = worker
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
        let deviceUID = running ? worker.preferredDeviceUID() : nil
        if running { onCaptureStateChanged?(true, deviceUID) }
        generation += 1
        let current = generation
        // Create the layer on the main actor before the session is configured.
        _ = previewLayer
        worker.setRunning(running, generation: current, deviceUID: deviceUID) { [weak self] actual in
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                self.isRunning = actual
                self.requestedRunning = actual
                self.onCaptureStateChanged?(actual, actual ? self.worker.preferredDeviceUID() : nil)
                for layer in [self.previewLayer] + self.hostLayers.allObjects { self.mirror(layer) }
            }
        }
    }
}
