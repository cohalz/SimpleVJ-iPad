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
            reloadTask = Task { [decks] in await decks?.reloadAll() }
        }
    }

    var frameRate: Int {
        didSet {
            if !Self.frameRates.contains(frameRate) { frameRate = 30 }
            defaults.set(frameRate, forKey: Keys.frameRate)
            renderer?.setFrameRate(frameRate)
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

    @ObservationIgnored private let defaults: any SettingsStorage
    @ObservationIgnored private let renderer: Renderer?
    @ObservationIgnored private weak var decks: DeckController?
    @ObservationIgnored private(set) var reloadTask: Task<Void, Never>?

    private enum Keys {
        static let resolution = "settings.resolution"
        static let frameRate = "settings.frameRate"
        static let audioEnabled = "settings.audioEnabled"
        static let audioVolume = "settings.audioVolume"
    }

    init(defaults: any SettingsStorage = UserDefaults.standard, renderer: Renderer?, decks: DeckController?) {
        self.defaults = defaults
        self.renderer = renderer
        self.decks = decks
        // 保存されていない・読めない値は既定値にする（720p・30fps・ミュート・音量 100%）
        resolution = (defaults.object(forKey: Keys.resolution) as? String).flatMap(ProcessingResolution.init(rawValue:)) ?? .hd720
        let savedRate = defaults.object(forKey: Keys.frameRate) as? Int ?? 30
        frameRate = Self.frameRates.contains(savedRate) ? savedRate : 30
        audioEnabled = defaults.object(forKey: Keys.audioEnabled) as? Bool ?? false
        let savedVolume = defaults.object(forKey: Keys.audioVolume) as? Double ?? 1
        audioVolume = min(max(savedVolume, 0), 1)

        // 起動時の値を反映する（init の中では didSet が呼ばれないため）
        applyResolution()
        renderer?.setFrameRate(frameRate)
        applyAudio()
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
