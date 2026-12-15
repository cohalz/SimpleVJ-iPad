import SwiftUI
import CoreImage

/// アプリのエントリーポイント。
/// 外部ディスプレイ用のシーンは Step 7 で追加する。
@main
struct SimpleVJApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var library = LibraryStore()

    /// アプリの間ずっと 1 つだけ使う。Metal が使えない環境では nil。
    private let renderer: Renderer? = {
        let renderer = Renderer()
        // 素材の取り込み（Step 3・4）ができるまでは、仮の素材をデッキに入れておく
        renderer?.updateState { state in
            state.deckA = TestPatternSource(label: "A", color: CIColor(red: 0.8, green: 0.1, blue: 0.2))
            state.deckB = TestPatternSource(label: "B", color: CIColor(red: 0.1, green: 0.3, blue: 0.8))
        }
        return renderer
    }()

    var body: some Scene {
        WindowGroup {
            ContentView(renderer: renderer, library: library)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // バックグラウンドでは GPU を使えないので、前面にあるときだけ描く
            if phase == .active {
                renderer?.start()
            } else {
                renderer?.pause()
            }
        }
    }
}
