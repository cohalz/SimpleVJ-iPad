import SwiftUI

/// アプリのエントリーポイント。
/// iPad の画面には操作画面を、外部ディスプレイにはマスター映像だけを出す（ExternalDisplaySceneDelegate）。
@main
struct SimpleVJApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    /// アプリの間ずっと 1 つだけ使う。Renderer は Metal が使えない環境では nil。
    private let services: AppServices
    @State private var library: LibraryStore
    @State private var decks: DeckController
    @State private var overlay: OverlayLayers
    @State private var mix: MixController
    @State private var effects: EffectsController
    @State private var settings: SettingsController
    @State private var tempo: TempoController

    init() {
        let services = AppServices.bootstrap()
        self.services = services
        let renderer = services.renderer
        let library = LibraryStore()
        // 初めて起動したときは、ロゴを最初から素材に入れておく
        library.addDefaultLogoIfNeeded()
        // その場で描く動画素材（8 種類）も最初から入れておく
        library.addDefaultGeneratorsIfNeeded()
        _library = State(initialValue: library)
        let decks = DeckController(renderer: renderer)
        _decks = State(initialValue: decks)
        let overlay = OverlayLayers(renderer: renderer)
        _overlay = State(initialValue: overlay)
        let mix = MixController(renderer: renderer)
        _mix = State(initialValue: mix)
        let tempo = TempoController(renderer: renderer, mix: mix)
        // 手でクロスフェーダーを触ったら自動切り替えを止める
        mix.tempo = tempo
        _tempo = State(initialValue: tempo)
        _effects = State(initialValue: EffectsController(renderer: renderer))
        // 保存した設定（処理解像度・フレームレート・素材音声）を Renderer とデッキにかける
        _settings = State(initialValue: SettingsController(renderer: renderer, decks: decks, overlay: overlay))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(
                renderer: services.renderer,
                library: library,
                decks: decks,
                overlay: overlay,
                mix: mix,
                effects: effects,
                externalDisplay: services.externalDisplay,
                settings: settings,
                tempo: tempo
            )
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // バックグラウンドでは GPU を使えないので、前面にあるときだけ描いて再生する
            if phase == .active {
                services.renderer?.start()
                CameraHub.shared.resume()
                AudioInput.shared.resume()
                decks.resumeAll()
                overlay.resumeAll()
            } else {
                decks.pauseAll()
                overlay.pauseAll()
                CameraHub.shared.suspend()
                AudioInput.shared.suspend()
                services.renderer?.pause()
            }
        }
    }
}
