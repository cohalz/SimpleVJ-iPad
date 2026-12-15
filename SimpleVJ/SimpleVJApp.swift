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
    @State private var mix: MixController
    @State private var effects: EffectsController

    init() {
        let services = AppServices.bootstrap()
        self.services = services
        let renderer = services.renderer
        _library = State(initialValue: LibraryStore())
        _decks = State(initialValue: DeckController(renderer: renderer))
        _mix = State(initialValue: MixController(renderer: renderer))
        _effects = State(initialValue: EffectsController(renderer: renderer))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(
                renderer: services.renderer,
                library: library,
                decks: decks,
                mix: mix,
                effects: effects,
                externalDisplay: services.externalDisplay
            )
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // バックグラウンドでは GPU を使えないので、前面にあるときだけ描いて再生する
            if phase == .active {
                services.renderer?.start()
                decks.resumeAll()
            } else {
                decks.pauseAll()
                services.renderer?.pause()
            }
        }
    }
}
