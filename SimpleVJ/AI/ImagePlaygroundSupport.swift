import ImagePlayground
import SwiftUI

/// Apple の画像生成画面（Image Playground）を開き、できた画像を受け取る。
/// iPadOS 18.1 より前では何もしない。外部サービス（ChatGPT など）のスタイルは出さず、端末の中だけで作る
struct ImagePlaygroundPresenter: ViewModifier {
    @Binding var isPresented: Bool
    let onImage: (URL) -> Void

    /// 端末の中で作れるスタイル
    @available(iOS 18.4, *)
    static var onDeviceStyles: [ImagePlaygroundStyle] {
        [.animation, .illustration, .sketch]
    }

    func body(content: Content) -> some View {
        if #available(iOS 18.4, *) {
            content
                .imagePlaygroundSheet(isPresented: $isPresented, concepts: []) { url in
                    onImage(url)
                }
                .imagePlaygroundGenerationStyle(.animation, in: Self.onDeviceStyles)
        } else if #available(iOS 18.1, *) {
            content
                .imagePlaygroundSheet(isPresented: $isPresented, concepts: []) { url in
                    onImage(url)
                }
        } else {
            content
        }
    }
}

/// この iPad で Apple の画像生成が使えるか（iPadOS 18.1 より前では使えない）
struct ImagePlaygroundAvailability: ViewModifier {
    @Binding var isSupported: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.1, *) {
            content.modifier(Reader(isSupported: $isSupported))
        } else {
            content.onAppear { isSupported = false }
        }
    }

    @available(iOS 18.1, *)
    private struct Reader: ViewModifier {
        @Binding var isSupported: Bool
        @Environment(\.supportsImagePlayground) private var supports

        func body(content: Content) -> some View {
            content
                .onAppear { isSupported = supports }
                .onChange(of: supports) { _, value in isSupported = value }
        }
    }
}
