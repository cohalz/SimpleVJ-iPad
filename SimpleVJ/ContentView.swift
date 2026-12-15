import SwiftUI

/// 操作画面。上にマスター映像のプレビュー、下に素材ライブラリを置く。
/// デッキ・クロスフェーダーは後のステップで足す。
struct ContentView: View {
    let renderer: Renderer?
    let library: LibraryStore

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 12) {
                preview
                    // iPadOS 26 以降はウィンドウの縦横比が自由に変わるので、プレビューは高さの 55% までにする
                    .frame(maxHeight: geometry.size.height * 0.55)
                LibraryView(store: library)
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
                .frame(maxWidth: .infinity)
        } else {
            Text("この端末では Metal が使えないため、映像を表示できません。")
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

#Preview {
    ContentView(renderer: Renderer(), library: LibraryStore())
}
