import SwiftUI

/// アプリのエントリーポイント。
/// 外部ディスプレイ用のシーンは Step 7 で追加する。
@main
struct SimpleVJApp: App {
    @Environment(\.scenePhase) private var scenePhase

    /// アプリの間ずっと 1 つだけ使う。Metal が使えない環境では nil。
    private let renderer: Renderer?
    @State private var library: LibraryStore
    @State private var decks: DeckController
    @State private var mix: MixController
    @State private var effects: EffectsController

    init() {
        let renderer = Renderer()
        self.renderer = renderer
        _library = State(initialValue: LibraryStore())
        _decks = State(initialValue: DeckController(renderer: renderer))
        _mix = State(initialValue: MixController(renderer: renderer))
        _effects = State(initialValue: EffectsController(renderer: renderer))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(renderer: renderer, library: library, decks: decks, mix: mix, effects: effects)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // バックグラウンドでは GPU を使えないので、前面にあるときだけ描いて再生する
            if phase == .active {
                renderer?.start()
                decks.resumeAll()
            } else {
                decks.pauseAll()
                renderer?.pause()
            }
        }
    }
}
