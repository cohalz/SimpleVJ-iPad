import SwiftUI

/// 操作画面。上からマスター映像のプレビュー、デッキ A/B、エフェクト、素材ライブラリ、ミックス操作を置く。
struct ContentView: View {
    let renderer: Renderer?
    let library: LibraryStore
    let decks: DeckController
    let mix: MixController
    let effects: EffectsController

    /// プレビューのドラッグを始めたときのクロスフェーダーの位置
    @State private var dragStartCrossfade: Double?

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 12) {
                preview
                    // iPadOS 26 以降はウィンドウの縦横比が自由に変わるので、プレビューは高さの 40% までにする
                    .frame(maxHeight: geometry.size.height * 0.4)
                DeckPanel(decks: decks, library: library)
                EffectPanel(effects: effects)
                LibraryView(store: library, decks: decks)
                MixBar(mix: mix)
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
                .overlay {
                    crossfadeDragArea
                }
                .frame(maxWidth: .infinity)
        } else {
            Text("この端末では Metal が使えないため、映像を表示できません。")
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// プレビューを左右にドラッグしてクロスフェーダーを動かす（右へ動かすと B に寄る）
    private var crossfadeDragArea: some View {
        GeometryReader { proxy in
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { value in
                            let start = dragStartCrossfade ?? mix.crossfade
                            dragStartCrossfade = start
                            mix.crossfade = MixController.crossfade(
                                from: start,
                                dragWidth: value.translation.width,
                                previewWidth: proxy.size.width
                            )
                        }
                        .onEnded { _ in
                            dragStartCrossfade = nil
                        }
                )
        }
        .accessibilityHidden(true)
    }
}

#Preview {
    let renderer = Renderer()
    ContentView(
        renderer: renderer,
        library: LibraryStore(),
        decks: DeckController(renderer: renderer),
        mix: MixController(renderer: renderer),
        effects: EffectsController(renderer: renderer)
    )
}
