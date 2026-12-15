import SwiftUI

/// 操作画面。上からマスター映像のプレビュー、デッキ A/B、素材ライブラリを置く。
/// クロスフェーダーは Step 5 で足す。
struct ContentView: View {
    let renderer: Renderer?
    let library: LibraryStore
    let decks: DeckController

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 12) {
                preview
                    // iPadOS 26 以降はウィンドウの縦横比が自由に変わるので、プレビューは高さの 45% までにする
                    .frame(maxHeight: geometry.size.height * 0.45)
                DeckPanel(decks: decks, library: library)
                LibraryView(store: library, decks: decks)
            }
            .padding()
        }
        .background(Color.black)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var preview: some View {
        if let renderer {
            OutputPreview(renderer: renderer)
                .aspectRatio(16 / 9, contentMode: .fit)
                // デッキが空で真っ黒でも、出力の範囲が分かるように枠を付ける
                .overlay {
                    Rectangle().stroke(Color.white.opacity(0.25), lineWidth: 1)
                }
                .frame(maxWidth: .infinity)
        } else {
            Text("この端末では Metal が使えないため、映像を表示できません。")
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

#Preview {
    let renderer = Renderer()
    ContentView(renderer: renderer, library: LibraryStore(), decks: DeckController(renderer: renderer))
}
