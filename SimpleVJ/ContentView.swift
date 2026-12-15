import SwiftUI

/// 操作画面。Step 1 では土台だけを置き、プレビュー・デッキ・ライブラリは後のステップで足す。
struct ContentView: View {
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Text("SimpleVJ")
                .font(.largeTitle.monospaced())
                .foregroundStyle(.white)
        }
    }
}

#Preview {
    ContentView()
}
