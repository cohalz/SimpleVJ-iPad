import CoreGraphics
import Foundation
import Observation

enum DeckID: String, CaseIterable, Identifiable, Sendable {
    case a = "A"
    case b = "B"

    var id: String { rawValue }
}

/// デッキ 1 台分の、画面に出す状態
struct DeckStatus: Equatable, Sendable {
    var item: MediaItem?
    var isLoading = false
    var speed: Double = 1
}

/// ライブラリの素材を入れる先
enum LoadTarget: Equatable, Sendable {
    case deck(DeckID)
    /// オーバーレイのレイヤー（0 始まり）
    case overlay(Int)
}

/// デッキ A/B への素材の読み込み・取り出し・再生速度を受け持ち、結果を Renderer に渡す。
@MainActor
@Observable
final class DeckController {
    /// ライブラリのタップで読み込む先（デッキ A・B かオーバーレイのレイヤー）
    var loadTarget: LoadTarget = .deck(.a)
    /// 最後に読み込み先にしたデッキ（オーバーレイが読み込み先のあいだも覚えておく）
    private var lastSelectedDeck: DeckID = .a

    /// 読み込み先のデッキ。オーバーレイが読み込み先のときは、最後に選んだデッキ。
    /// 入れると、そのデッキが読み込み先になる
    var selectedDeck: DeckID {
        get {
            if case .deck(let deck) = loadTarget { return deck }
            return lastSelectedDeck
        }
        set {
            lastSelectedDeck = newValue
            loadTarget = .deck(newValue)
        }
    }
    private(set) var status: [DeckID: DeckStatus] = [.a: DeckStatus(), .b: DeckStatus()]
    var errorMessage: String?

    @ObservationIgnored private let renderer: Renderer?
    @ObservationIgnored private var videos: [DeckID: VideoSource] = [:]
    /// 読み込みの世代。読み込み中に別の素材をタップされたら、古い方の結果は捨てる
    @ObservationIgnored private var loadGeneration: [DeckID: Int] = [:]
    @ObservationIgnored private var isActive = true
    /// 読み込んだ素材のファイル（処理解像度を変えたときに読み込み直すため）
    @ObservationIgnored private var loadedURLs: [DeckID: URL] = [:]
    /// 素材音声の設定（新しく読み込む動画にもかける）
    @ObservationIgnored private var audioEnabled = false
    @ObservationIgnored private var audioVolume = 1.0

    /// 素材のファイルを開く関数。テストでは読み込みの遅さを再現するために差し替える。
    typealias SourceOpener = @MainActor (MediaItem, URL, CGFloat) async throws -> any FrameSource
    @ObservationIgnored private let openSource: SourceOpener

    init(renderer: Renderer?, openSource: @escaping SourceOpener = { try await DeckController.openSource($0, url: $1, maxLongSide: $2) }) {
        self.renderer = renderer
        self.openSource = openSource
    }

    /// 動画は VideoSource、画像は StillImageSource として開く
    /// `transparentText` を true にすると、文字・ロゴの素材を透明な背景で描く（オーバーレイ用）
    static func openSource(_ item: MediaItem, url: URL, maxLongSide: CGFloat, transparentText: Bool = false) async throws -> any FrameSource {
        switch item.kind {
        case .video:
            return try await VideoSource.open(url: url, maxLongSide: maxLongSide)
        case .image:
            return try await StillImageSource.open(url: url, maxLongSide: maxLongSide)
        case .text:
            guard let spec = item.text else { throw TextSourceError.missingSpec }
            return try await TextSource.open(spec, maxLongSide: maxLongSide, transparent: transparentText)
        case .logo:
            guard let spec = item.logo else { throw LogoSourceError.missingSpec }
            return try await LogoSource.open(spec, maxLongSide: maxLongSide, transparent: transparentText)
        case .generator:
            guard let spec = item.generator else { throw GeneratorSourceError.missingSpec }
            return GeneratorSource.open(spec, maxLongSide: maxLongSide, transparent: transparentText)
        case .scene:
            // 背景が「なし」のシーンは、デッキでもオーバーレイでも図形の外が透明になる
            guard let spec = item.scene else { throw SceneSourceError.missingSpec }
            return SceneSource.open(spec, maxLongSide: maxLongSide)
        case .shader:
            guard let spec = item.shader else { throw ShaderSourceError.missingSpec }
            return try await ShaderSource.open(spec, maxLongSide: maxLongSide, transparent: transparentText)
        case .waveform:
            // 背景は黒。オーバーレイでは黒を透明にして、波形だけを重ねる
            guard let spec = item.waveform else { throw WaveformSourceError.missingSpec }
            return try await WaveformSource.open(spec, maxLongSide: maxLongSide, transparent: transparentText)
        case .camera:
            guard let spec = item.camera else { throw CameraError.cannotConfigure }
            return try await CameraSource.open(spec, maxLongSide: maxLongSide)
        case .nameTag:
            guard let spec = item.nameTag else { throw NameTagSourceError.missingSpec }
            return try await NameTagSource.open(spec, iconURL: item.fileName.isEmpty ? nil : url, maxLongSide: maxLongSide, transparent: transparentText)
        }
    }

    func status(of deck: DeckID) -> DeckStatus {
        status[deck] ?? DeckStatus()
    }

    // MARK: - 読み込み・取り出し

    /// 素材をデッキに読み込む。`deck` を省くと、選択中のデッキに読み込む。
    func load(_ item: MediaItem, url: URL, into deck: DeckID? = nil) async {
        let deck = deck ?? selectedDeck
        let generation = (loadGeneration[deck] ?? 0) + 1
        loadGeneration[deck] = generation
        status[deck, default: DeckStatus()].isLoading = true

        let maxLongSide = maxSourceLongSide
        let source: any FrameSource
        do {
            source = try await openSource(item, url, maxLongSide)
        } catch {
            if loadGeneration[deck] == generation {
                status[deck, default: DeckStatus()].isLoading = false
                errorMessage = "素材を読み込めませんでした: \(error.localizedDescription)"
            }
            return
        }

        // 待っている間に別の素材が選ばれていたら、この結果は使わずに手放す
        guard loadGeneration[deck] == generation else {
            (source as? VideoSource)?.release()
            return
        }

        releaseVideo(of: deck)
        if let video = source as? VideoSource {
            video.setSpeed(status(of: deck).speed)
            video.setAudio(enabled: audioEnabled, volume: audioVolume)
            videos[deck] = video
            if isActive { video.play() }
        }
        setRendererSource(source, for: deck)
        status[deck, default: DeckStatus()].item = item
        status[deck, default: DeckStatus()].isLoading = false
        loadedURLs[deck] = url
    }

    /// 読み込み中の素材を、いまの処理解像度で読み込み直す（解像度を変えたときに呼ぶ）
    func reloadAll() async {
        for deck in DeckID.allCases {
            guard let item = status(of: deck).item, let url = loadedURLs[deck] else { continue }
            await load(item, url: url, into: deck)
        }
    }

    // MARK: - 素材音声

    func setAudio(enabled: Bool, volume: Double) {
        audioEnabled = enabled
        audioVolume = min(max(volume, 0), 1)
        videos.values.forEach { $0.setAudio(enabled: audioEnabled, volume: audioVolume) }
    }

    /// デッキを空にする
    func eject(_ deck: DeckID) {
        // 読み込み中のものがあれば、その結果も捨てる
        loadGeneration[deck, default: 0] += 1
        releaseVideo(of: deck)
        setRendererSource(nil, for: deck)
        loadedURLs[deck] = nil
        status[deck, default: DeckStatus()].item = nil
        status[deck, default: DeckStatus()].isLoading = false
    }

    /// 直した素材（文字の素材など）を使っているデッキを、新しい内容で読み込み直す
    func reloadDecks(using item: MediaItem, url: URL) async {
        for deck in DeckID.allCases where status(of: deck).item?.id == item.id {
            await load(item, url: url, into: deck)
        }
    }

    /// ライブラリから消す素材を使っているデッキを空にする（再生中のファイルを消さないように）
    func ejectDecks(using item: MediaItem) {
        for deck in DeckID.allCases where status(of: deck).item?.id == item.id {
            eject(deck)
        }
    }

    // MARK: - 再生速度

    func setSpeed(_ speed: Double, for deck: DeckID) {
        let clamped = min(max(speed, VideoSource.speedRange.lowerBound), VideoSource.speedRange.upperBound)
        status[deck, default: DeckStatus()].speed = clamped
        videos[deck]?.setSpeed(clamped)
    }

    // MARK: - アプリの前面・背面

    /// バックグラウンドに回るときに再生を止める
    func pauseAll() {
        isActive = false
        videos.values.forEach { $0.pause() }
    }

    /// 前面に戻ったら再生を再開する
    func resumeAll() {
        isActive = true
        videos.values.forEach { $0.play() }
    }

    // MARK: - テスト用

    func videoSource(of deck: DeckID) -> VideoSource? {
        videos[deck]
    }

    // MARK: - 内部

    /// 素材は処理解像度の長い辺まで縮小して読む（それ以上の解像度は使わないため）
    private var maxSourceLongSide: CGFloat {
        let size = renderer?.currentState.resolution.size ?? ProcessingResolution.hd1080.size
        return max(size.width, size.height)
    }

    private func releaseVideo(of deck: DeckID) {
        videos[deck]?.release()
        videos[deck] = nil
    }

    private func setRendererSource(_ source: (any FrameSource)?, for deck: DeckID) {
        renderer?.updateState { state in
            switch deck {
            case .a: state.deckA = source
            case .b: state.deckB = source
            }
        }
    }
}
