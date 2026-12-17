import SwiftUI

/// プログラムの素材の設定画面。色 2 つを選び直せる。プログラムは読むだけ
struct ShaderEditorView: View {
    let onSave: (ShaderSpec) -> Void
    @State private var spec: ShaderSpec
    @Environment(\.dismiss) private var dismiss

    init(initial: ShaderSpec, onSave: @escaping (ShaderSpec) -> Void) {
        self.onSave = onSave
        _spec = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ShaderPreview(spec: spec)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal)
                    .padding(.top, 8)
                Form {
                    Section("メインの色（c1）") {
                        GeneratorColorRow(selection: $spec.primary)
                    }
                    Section("サブの色（c2）") {
                        GeneratorColorRow(selection: $spec.secondary)
                    }
                    Section("プログラム（読むだけ）") {
                        ShaderCodeView(code: spec.code)
                    }
                }
            }
            .navigationTitle(spec.name)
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
