import SwiftUI

/// 操作画面。Step 2 ではマスター映像のプレビューだけを置く。
/// デッキ・ライブラリ・クロスフェーダーは後のステップで足す。
struct ContentView: View {
    let renderer: Renderer?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let renderer {
                OutputPreview(renderer: renderer)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .padding()
            } else {
                Text("この端末では Metal が使えないため、映像を表示できません。")
                    .foregroundStyle(.white)
            }
        }
    }
}

#Preview {
    ContentView(renderer: Renderer())
}
