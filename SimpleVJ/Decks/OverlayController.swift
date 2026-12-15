import CoreGraphics
import Foundation
import Observation

/// オーバーレイ（A/B を混ぜた映像の上に重ねる 1 枚）への読み込み・表示 / 非表示・不透明度・取り出しを受け持つ。
/// 文字の素材は背景を透明にして読み込むので、文字だけが映像の上に乗る。
@MainActor
@Observable
final class OverlayController {
    private(set) var item: MediaItem?
    private(set) var isLoading = false
    var errorMessage: String?

    var isVisible = true {
        didSet { renderer?.updateState { [isVisible] in $0.overlayVisible = isVisible } }
    }

    /// 不透明度（0〜1）
    var opacity: Double = 1 {
        didSet {
            let clamped = min(max(opacity.isFinite ? opacity : 1, 0), 1)
            if clamped != opacity { opacity = clamped }
            renderer?.updateState { [opacity] in $0.overlayOpacity = opacity }
        }
    }

    typealias SourceOpener = @MainActor (MediaItem, URL, CGFloat) async throws -> any FrameSource

    @ObservationIgnored private let renderer: Renderer?
    @ObservationIgnored private let openSource: SourceOpener
    @ObservationIgnored private var video: VideoSource?
    @ObservationIgnored private var loadedURL: URL?
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var isActive = true

    init(
        renderer: Renderer?,
        openSource: @escaping SourceOpener = { try await DeckController.openSource($0, url: $1, maxLongSide: $2, transparentText: true) }
    ) {
        self.renderer = renderer
        self.openSource = openSource
    }

    // MARK: - 読み込み・取り出し

    func load(_ item: MediaItem, url: URL) async {
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        let maxLongSide = maxSourceLongSide

        let source: any FrameSource
        do {
            source = try await openSource(item, url, maxLongSide)
        } catch {
            if generation == loadGeneration {
                isLoading = false
                errorMessage = "オーバーレイに読み込めませんでした: \(error.localizedDescription)"
            }
            return
        }
        // 待っている間に別の素材が選ばれていたら、この結果は使わずに手放す
        guard generation == loadGeneration else {
            (source as? VideoSource)?.release()
            return
        }

        releaseVideo()
        if let video = source as? VideoSource {
            // オーバーレイの動画の音は出さない（音はデッキの素材から出す）
            video.setAudio(enabled: false, volume: 0)
            self.video = video
            if isActive { video.play() }
        }
        renderer?.updateState { $0.overlay = source }
        self.item = item
        loadedURL = url
        isLoading = false
    }

    func eject() {
        loadGeneration += 1
        releaseVideo()
        renderer?.updateState { $0.overlay = nil }
        item = nil
        loadedURL = nil
        isLoading = false
    }

    /// ライブラリから消す素材を使っていたら外す
    func ejectIfUsing(_ item: MediaItem) {
        if self.item?.id == item.id { eject() }
    }

    /// 直した素材（文字の素材）を使っていたら読み込み直す
    func reload(using item: MediaItem, url: URL) async {
        guard self.item?.id == item.id else { return }
        await load(item, url: url)
    }

    /// 処理解像度を変えたときに読み込み直す
    func reloadAll() async {
        guard let item, let loadedURL else { return }
        await load(item, url: loadedURL)
    }

    // MARK: - アプリの前面・背面

    func pauseAll() {
        isActive = false
        video?.pause()
    }

    func resumeAll() {
        isActive = true
        video?.play()
    }

    /// テスト用
    var videoSource: VideoSource? { video }

    // MARK: - 内部

    private var maxSourceLongSide: CGFloat {
        let size = renderer?.currentState.resolution.size ?? ProcessingResolution.hd1080.size
        return max(size.width, size.height)
    }

    private func releaseVideo() {
        video?.release()
        video = nil
    }
}
