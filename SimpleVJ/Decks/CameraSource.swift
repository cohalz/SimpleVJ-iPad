@preconcurrency import AVFoundation
import CoreImage
import os

/// カメラの撮影の仕組み（テストでは偽物に差し替える）
protocol CameraCapturing: AnyObject, Sendable {
    /// `choice` のカメラで撮り始める（撮っていれば切り替える）。撮れたコマは `onFrame` で渡す。
    /// カメラが見つからないときは投げる
    func start(_ choice: CameraChoice, longSide: CGFloat, onFrame: @escaping @Sendable (CIImage) -> Void) throws
    func stop()
}

enum CameraError: LocalizedError, Equatable {
    case notFound(String)
    case denied
    case cannotConfigure

    var errorDescription: String? {
        switch self {
        case .notFound(let name): "\(name)が見つかりません。外付けカメラなら、つながっているか確かめてください。"
        case .denied: "カメラを使えません。設定アプリの「SimpleVJ」でカメラを許可してください。"
        case .cannotConfigure: "カメラの準備ができませんでした。"
        }
    }
}

/// カメラの撮影を 1 か所にまとめる。iPad は同時に 1 つのカメラしか使えないので、
/// 同じカメラを入れたデッキやレイヤーは 1 つの撮影の映像を分けて使い、別のカメラが選ばれたらそちらに切り替える。
/// 使っている素材（予約）がなくなったら撮影を止める。
final class CameraHub: @unchecked Sendable {
    static let shared = CameraHub(capture: AVCameraCapture())

    private struct Reservation {
        let choice: CameraChoice
        let longSide: CGFloat
    }

    private struct State {
        var reservations: [UUID: Reservation] = [:]
        /// 予約した順。最後の予約のカメラで撮る
        var order: [UUID] = []
        /// いま撮っているカメラと大きさ
        var active: Reservation?
        /// カメラごとの最後のコマ（止まっている間や、別のカメラに切り替わったあとも出す）
        var frames: [CameraChoice: CIImage] = [:]
        /// アプリが裏に回っている間は撮らない
        var suspended = false
    }

    private let capture: any CameraCapturing
    private let state = OSAllocatedUnfairLock(initialState: State())
    /// start / stop の呼び出しを 1 つずつにする
    private let captureLock = NSLock()

    init(capture: any CameraCapturing) {
        self.capture = capture
    }

    /// カメラを使う予約をする。返した予約を手放すと（参照がなくなると）予約を外す
    func reserve(_ choice: CameraChoice, longSide: CGFloat) throws -> CameraReservation {
        let id = UUID()
        state.withLock {
            $0.reservations[id] = Reservation(choice: choice, longSide: longSide)
            $0.order.append(id)
        }
        do {
            try reconcile()
        } catch {
            state.withLock {
                $0.reservations[id] = nil
                $0.order.removeAll { $0 == id }
            }
            try? reconcile()
            throw error
        }
        return CameraReservation(hub: self, id: id, choice: choice)
    }

    fileprivate func release(_ id: UUID) {
        state.withLock {
            $0.reservations[id] = nil
            $0.order.removeAll { $0 == id }
        }
        try? reconcile()
    }

    /// `choice` のカメラの最後のコマ。まだ撮れていなければ nil
    func frame(for choice: CameraChoice) -> CIImage? {
        state.withLock { $0.frames[choice] }
    }

    /// 撮っているカメラ（テスト・表示用）
    var activeChoice: CameraChoice? {
        state.withLock { $0.active?.choice }
    }

    /// アプリが裏に回ったら止める（最後のコマは残す）
    func suspend() {
        state.withLock { $0.suspended = true }
        try? reconcile()
    }

    func resume() {
        state.withLock { $0.suspended = false }
        try? reconcile()
    }

    /// 予約に合わせて、撮るカメラを決めて始める・切り替える・止める
    private func reconcile() throws {
        captureLock.lock()
        defer { captureLock.unlock() }
        let (wanted, current) = state.withLock { state -> (Reservation?, Reservation?) in
            guard !state.suspended, let last = state.order.last, let reservation = state.reservations[last] else {
                return (nil, state.active)
            }
            // 同じカメラを使う予約のうち、いちばん大きい解像度で撮る
            let longSide = state.reservations.values
                .filter { $0.choice == reservation.choice }
                .map(\.longSide)
                .max() ?? reservation.longSide
            return (Reservation(choice: reservation.choice, longSide: longSide), state.active)
        }
        guard wanted?.choice != current?.choice || wanted?.longSide != current?.longSide else { return }
        guard let wanted else {
            capture.stop()
            state.withLock { $0.active = nil }
            return
        }
        let choice = wanted.choice
        try capture.start(choice, longSide: wanted.longSide) { [weak self] image in
            self?.state.withLock { $0.frames[choice] = image }
        }
        state.withLock { $0.active = wanted }
    }
}

/// カメラを使う予約。参照がなくなると予約を外す（デッキやレイヤーから素材を外したとき）
final class CameraReservation: Sendable {
    private let hub: CameraHub
    private let id: UUID
    let choice: CameraChoice

    fileprivate init(hub: CameraHub, id: UUID, choice: CameraChoice) {
        self.hub = hub
        self.id = id
        self.choice = choice
    }

    deinit {
        hub.release(id)
    }
}

/// デッキやレイヤーに入れたカメラの素材。いちばん新しいコマを返す
final class CameraSource: FrameSource, Sendable {
    private let reservation: CameraReservation
    private let hub: CameraHub

    init(reservation: CameraReservation, hub: CameraHub) {
        self.reservation = reservation
        self.hub = hub
    }

    /// カメラを使う許可を確かめてから（まだなら聞いてから）、撮影を予約する
    static func open(_ spec: CameraSpec, maxLongSide: CGFloat, hub: CameraHub = .shared) async throws -> CameraSource {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { throw CameraError.denied }
        default:
            throw CameraError.denied
        }
        return try open(spec, maxLongSide: maxLongSide, hubWithoutPermissionCheck: hub)
    }

    /// 許可を確かめずに予約する（テスト用）
    static func open(_ spec: CameraSpec, maxLongSide: CGFloat, hubWithoutPermissionCheck hub: CameraHub) throws -> CameraSource {
        let reservation = try hub.reserve(spec.choice, longSide: maxLongSide)
        return CameraSource(reservation: reservation, hub: hub)
    }

    func frame(at time: TimeInterval) -> CIImage? {
        hub.frame(for: reservation.choice)
    }
}

/// AVFoundation でカメラを撮る。設定と開始・停止は専用のキューで行う
final class AVCameraCapture: NSObject, CameraCapturing, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "SimpleVJ.Camera.session")
    private let frameQueue = DispatchQueue(label: "SimpleVJ.Camera.frames")
    private let handler = OSAllocatedUnfairLock<(@Sendable (CIImage) -> Void)?>(initialState: nil)
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?

    override init() {
        super.init()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        // 描くのが間に合わないコマは捨てる（遅れをためない）
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: frameQueue)
    }

    func start(_ choice: CameraChoice, longSide: CGFloat, onFrame: @escaping @Sendable (CIImage) -> Void) throws {
        guard let device = CameraCatalog.device(for: choice) else { throw CameraError.notFound(choice.displayName) }
        handler.withLock { $0 = onFrame }
        sessionQueue.async { [self] in
            configure(device: device, mirrored: choice.isMirrored, longSide: longSide)
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        handler.withLock { $0 = nil }
        sessionQueue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func configure(device: AVCaptureDevice, mirrored: Bool, longSide: CGFloat) {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        for input in session.inputs { session.removeInput(input) }
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return }
        session.addInput(input)
        if !session.outputs.contains(output), session.canAddOutput(output) {
            session.addOutput(output)
        }
        let preset: AVCaptureSession.Preset = longSide > 1280 ? .hd1920x1080 : .hd1280x720
        session.sessionPreset = session.canSetSessionPreset(preset) ? preset : .high
        // 画面を分けてほかのアプリを使っていても、許される機種では撮り続ける
        if session.isMultitaskingCameraAccessSupported {
            session.isMultitaskingCameraAccessEnabled = true
        }
        if let connection = output.connection(with: .video) {
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = mirrored
            }
        }
        // 画面の向き（横向き）に合わせて回す
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        rotationCoordinator = coordinator
        applyRotation(coordinator.videoRotationAngleForHorizonLevelCapture)
        rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelCapture
            self?.sessionQueue.async { self?.applyRotation(angle) }
        }
    }

    private func applyRotation(_ angle: CGFloat) {
        guard let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(angle) else { return }
        connection.videoRotationAngle = angle
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let image = CIImage(cvPixelBuffer: buffer)
        handler.withLock { $0 }?(image)
    }
}
