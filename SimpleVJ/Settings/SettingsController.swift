import AVFoundation
import Foundation
import Observation

/// 設定の保存先。アプリでは UserDefaults、テストではメモリ上の辞書を使う。
protocol SettingsStorage: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: SettingsStorage {}

/// アプリの設定。変えるとすぐに Renderer とデッキに反映し、UserDefaults に保存する。
@MainActor
@Observable
final class SettingsController {
    static let frameRates = [30, 60]

    /// 処理解像度。変えると読み込み中の素材も新しい解像度で読み込み直す。
    var resolution: ProcessingResolution {
        didSet {
            guard resolution != oldValue else { return }
            defaults.set(resolution.rawValue, forKey: Keys.resolution)
            applyResolution()
            reloadTask?.cancel()
            reloadTask = Task { [decks, overlay] in
                await decks?.reloadAll()
                await overlay?.reloadAll()
            }
        }
    }

    var frameRate: Int {
        didSet {
            if !Self.frameRates.contains(frameRate) { frameRate = 30 }
            defaults.set(frameRate, forKey: Keys.frameRate)
            renderer?.setFrameRate(effectiveFrameRate)
        }
    }

    /// 素材音声を出すか。既定はミュート。
    var audioEnabled: Bool {
        didSet {
            defaults.set(audioEnabled, forKey: Keys.audioEnabled)
            applyAudio()
        }
    }

    /// 素材音声の音量（0〜1）
    var audioVolume: Double {
        didSet {
            let clamped = min(max(audioVolume.isFinite ? audioVolume : 1, 0), 1)
            if clamped != audioVolume { audioVolume = clamped }
            defaults.set(audioVolume, forKey: Keys.audioVolume)
            applyAudio()
        }
    }

    /// 端末の温度の状態。serious 以上になるとフレームレートを自動で下げる。
    private(set) var thermalState: ProcessInfo.ThermalState = .nominal

    /// 実際に Renderer にかけるフレームレート（設定値と端末の温度から決める）
    var effectiveFrameRate: Int {
        Self.frameRate(setting: frameRate, thermalState: thermalState)
    }

    /// 温度のためにフレームレートを下げているか
    var isThrottled: Bool {
        effectiveFrameRate < frameRate
    }

    /// 温度に応じたフレームレート。serious では 30fps まで、critical では 20fps まで下げる。
    nonisolated static func frameRate(setting: Int, thermalState: ProcessInfo.ThermalState) -> Int {
        switch thermalState {
        case .serious: min(setting, 30)
        case .critical: min(setting, 20)
        default: setting
        }
    }

    /// 端末の温度の変化を受け取る（通知から呼ぶ。テストからも呼ぶ）
    func updateThermalState(_ state: ProcessInfo.ThermalState) {
        thermalState = state
        renderer?.setFrameRate(effectiveFrameRate)
    }

    @ObservationIgnored private var thermalObserver: (any NSObjectProtocol)?
    @ObservationIgnored private let defaults: any SettingsStorage
    @ObservationIgnored private let renderer: Renderer?
    @ObservationIgnored private weak var decks: DeckController?
    @ObservationIgnored private weak var overlay: OverlayController?
    @ObservationIgnored private(set) var reloadTask: Task<Void, Never>?

    private enum Keys {
        static let resolution = "settings.resolution"
        static let frameRate = "settings.frameRate"
        static let audioEnabled = "settings.audioEnabled"
        static let audioVolume = "settings.audioVolume"
    }

    init(
        defaults: any SettingsStorage = UserDefaults.standard,
        renderer: Renderer?,
        decks: DeckController?,
        overlay: OverlayController? = nil
    ) {
        self.defaults = defaults
        self.renderer = renderer
        self.decks = decks
        self.overlay = overlay
        // 保存されていない・読めない値は既定値にする（720p・30fps・ミュート・音量 100%）
        resolution = (defaults.object(forKey: Keys.resolution) as? String).flatMap(ProcessingResolution.init(rawValue:)) ?? .hd720
        let savedRate = defaults.object(forKey: Keys.frameRate) as? Int ?? 30
        frameRate = Self.frameRates.contains(savedRate) ? savedRate : 30
        audioEnabled = defaults.object(forKey: Keys.audioEnabled) as? Bool ?? false
        let savedVolume = defaults.object(forKey: Keys.audioVolume) as? Double ?? 1
        audioVolume = min(max(savedVolume, 0), 1)

        // 起動時の値を反映する（init の中では didSet が呼ばれないため）
        thermalState = ProcessInfo.processInfo.thermalState
        applyResolution()
        renderer?.setFrameRate(effectiveFrameRate)
        applyAudio()

        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            let state = ProcessInfo.processInfo.thermalState
            MainActor.assumeIsolated {
                self?.updateThermalState(state)
            }
        }
    }

    private func applyResolution() {
        let resolution = resolution
        renderer?.updateState { $0.resolution = resolution }
    }

    private func applyAudio() {
        decks?.setAudio(enabled: audioEnabled, volume: audioVolume)
        guard audioEnabled else { return }
        // 消音スイッチが入っていても素材音声を出し、他のアプリの音とは混ぜる
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
    }
}
