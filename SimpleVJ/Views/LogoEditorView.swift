import SwiftUI

/// ロゴの素材の編集画面。上に 16:9 の見本、下に大きさ・配置・色を並べる。
struct LogoEditorView: View {
    let onSave: (LogoSpec) -> Void
    @State private var spec: LogoSpec
    @Environment(\.dismiss) private var dismiss

    init(initial: LogoSpec, onSave: @escaping (LogoSpec) -> Void) {
        self.onSave = onSave
        _spec = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                LogoPreview(spec: spec)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal)
                    .padding(.top, 8)
                Form {
                    Section {
                        HStack {
                            Image(systemName: "minus.magnifyingglass")
                                .foregroundStyle(.secondary)
                            Slider(value: $spec.sizeRatio, in: LogoSpec.sizeRange)
                                .accessibilityLabel("ロゴの大きさ")
                            Image(systemName: "plus.magnifyingglass")
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("大きさ（画面の幅の \(Int((spec.sizeRatio * 100).rounded()))%）")
                    }
                    Section("配置") {
                        PositionGrid(selection: $spec.position)
                    }
                    Section("色") {
                        ColorRow(selection: $spec.color)
                    }
                }
            }
            .navigationTitle("ロゴの素材")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(spec)
                        dismiss()
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .largeSheetIfAvailable()
    }
}

/// ロゴの見本。描くのは軽いので、設定が変わるたびにその場で描き直す
private struct LogoPreview: View {
    let spec: LogoSpec

    var body: some View {
        GeometryReader { proxy in
            let size = CGSize(width: max(proxy.size.width, 1), height: max(proxy.size.height, 1))
            if let image = LogoRenderer.cgImage(spec, size: CGSize(width: size.width * 2, height: size.height * 2)) {
                Image(decorative: image, scale: 2)
                    .resizable()
            } else {
                Color.black
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .background(Color.black)
    }
}
