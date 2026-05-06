import AVFoundation
import AppKit
import Combine
import Photos

final class CameraManager: NSObject, ObservableObject {
    enum CameraStatus: Equatable {
        case unauthorized
        case noDevice
        case ready
        case running
    }

    enum Defaults {
        static let mirrorImage = "mirrorImage"
        static let timer = "selfTimerSeconds"
        static let camera = "selectedCameraID"
    }

    @Published private(set) var status: CameraStatus = .ready
    @Published private(set) var statusMessage: String?
    @Published private(set) var countdownRemaining: Int = 0

    @Published var isMirrored: Bool {
        didSet {
            UserDefaults.standard.set(isMirrored, forKey: Defaults.mirrorImage)
            applyMirroring()
        }
    }

    @Published var selfTimerSeconds: Int {
        didSet {
            UserDefaults.standard.set(selfTimerSeconds, forKey: Defaults.timer)
        }
    }

    @Published private(set) var selectedCameraID: String?

    let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let sessionQueue = DispatchQueue(label: "app.lookingglass.session")
    private var configured = false
    private var countdownTimer: Timer?

    override init() {
        let d = UserDefaults.standard
        self.isMirrored = d.object(forKey: Defaults.mirrorImage) as? Bool ?? true
        self.selfTimerSeconds = d.integer(forKey: Defaults.timer)
        self.selectedCameraID = d.string(forKey: Defaults.camera)
        super.init()
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized, .notDetermined: status = .ready
        default: status = .unauthorized
        }
    }

    var availableCameras: [AVCaptureDevice] {
        var deviceTypes: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
        if #available(macOS 14.0, *) {
            deviceTypes += [.external, .continuityCamera, .deskViewCamera]
        } else {
            deviceTypes.append(.externalUnknown)
        }
        return AVCaptureDevice.DiscoverySession(
            deviceTypes: deviceTypes,
            mediaType: .video,
            position: .unspecified
        ).devices
    }

    var activeCamera: AVCaptureDevice? {
        if let id = selectedCameraID,
           let device = availableCameras.first(where: { $0.uniqueID == id }) {
            return device
        }
        return AVCaptureDevice.default(for: .video)
    }

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            sessionQueue.async { [weak self] in self?.ensureConfiguredAndRun() }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                if granted {
                    self.sessionQueue.async { self.ensureConfiguredAndRun() }
                } else {
                    self.publish(status: .unauthorized)
                }
            }
        default:
            publish(status: .unauthorized)
        }
    }

    func stop() {
        cancelCountdown()
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { self.session.stopRunning() }
            if self.configured { self.publish(status: .ready) }
        }
    }

    func selectCamera(_ device: AVCaptureDevice) {
        selectedCameraID = device.uniqueID
        UserDefaults.standard.set(device.uniqueID, forKey: Defaults.camera)
        sessionQueue.async { [weak self] in self?.swapInput(to: device) }
    }

    func capture() {
        if selfTimerSeconds > 0 {
            startCountdown(from: selfTimerSeconds)
        } else {
            actuallyCapture()
        }
    }

    private func startCountdown(from seconds: Int) {
        cancelCountdown()
        countdownRemaining = seconds
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.countdownRemaining -= 1
            if self.countdownRemaining <= 0 {
                timer.invalidate()
                self.countdownTimer = nil
                self.actuallyCapture()
            }
        }
    }

    private func cancelCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        if Thread.isMainThread {
            countdownRemaining = 0
        } else {
            DispatchQueue.main.async { [weak self] in self?.countdownRemaining = 0 }
        }
    }

    private func actuallyCapture() {
        sessionQueue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            let settings = AVCapturePhotoSettings()
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    private func swapInput(to device: AVCaptureDevice) {
        let wasRunning = session.isRunning
        if wasRunning { session.stopRunning() }

        session.beginConfiguration()
        for input in session.inputs { session.removeInput(input) }
        if let newInput = try? AVCaptureDeviceInput(device: device),
           session.canAddInput(newInput) {
            session.addInput(newInput)
        }
        session.commitConfiguration()

        applyMirroringOnQueue()

        if wasRunning {
            session.startRunning()
            publish(status: .running)
        }
    }

    private func ensureConfiguredAndRun() {
        if !configured { configure() }
        guard configured else { return }
        if !session.isRunning { session.startRunning() }
        publish(status: .running)
    }

    private func configure() {
        session.beginConfiguration()
        session.sessionPreset = .high

        guard let device = activeCamera,
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            session.commitConfiguration()
            publish(status: .noDevice)
            return
        }
        session.addInput(input)

        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
        }

        session.commitConfiguration()
        applyMirroringOnQueue()
        configured = true
    }

    private func applyMirroring() {
        sessionQueue.async { [weak self] in self?.applyMirroringOnQueue() }
    }

    private func applyMirroringOnQueue() {
        guard let connection = photoOutput.connection(with: .video),
              connection.isVideoMirroringSupported else { return }
        connection.automaticallyAdjustsVideoMirroring = false
        connection.isVideoMirrored = isMirrored
    }

    private func publish(status: CameraStatus) {
        DispatchQueue.main.async { [weak self] in self?.status = status }
    }

    private func publishMessage(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            self?.statusMessage = text
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if self?.statusMessage == text { self?.statusMessage = nil }
            }
        }
    }
}

extension CameraManager: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation() else {
            publishMessage("Capture failed")
            return
        }
        savePhoto(data: data)
    }

    private func savePhoto(data: Data) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] auth in
            guard auth == .authorized || auth == .limited else {
                self?.publishMessage("Photos permission needed")
                return
            }
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: data, options: nil)
            }) { success, _ in
                self?.publishMessage(success ? "Saved to Photos" : "Save failed")
            }
        }
    }
}
