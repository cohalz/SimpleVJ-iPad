import SwiftUI

/// ジェネレーターの素材の設定画面。上に動いている見本、下に色・速さ・拍を並べる。
struct GeneratorEditorView: View {
    let onSave: (GeneratorSpec) -> Void
    @State private var spec: GeneratorSpec
    @Environment(\.dismiss) private var dismiss

    init(initial: GeneratorSpec, onSave: @escaping (GeneratorSpec) -> Void) {
        self.onSave = onSave
        _spec = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeneratorPreview(spec: spec)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal)
                    .padding(.top, 8)
                Form {
                    Section("メインの色") {
                        GeneratorColorRow(selection: $spec.primary)
                    }
                    Section("サブの色") {
                        GeneratorColorRow(selection: $spec.secondary)
                    }
                    Section {
                        HStack {
                            Image(systemName: "tortoise")
                                .foregroundStyle(.secondary)
                            Slider(value: $spec.speed, in: 0...1)
                                .accessibilityLabel("速さ")
                            Image(systemName: "hare")
                                .foregroundStyle(.secondary)
                        }
                        Toggle("拍に合わせる", isOn: $spec.beatSync)
                    } header: {
                        Text("動き")
                    } footer: {
                        Text("拍に合わせると、テンポの拍の頭で動きが強まります。見本は 120 BPM で動きます。")
                    }
                }
            }
            .navigationTitle(spec.pattern.displayName)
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

/// 動いている見本。画面の更新に合わせて、小さい解像度で描き直す
private struct GeneratorPreview: View {
    let spec: GeneratorSpec
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation) { timeline in
            let time = timeline.date.timeIntervalSince(start)
            // 見本は 120 BPM（1 秒に 2 拍）で動かす
            if let image = GeneratorRenderer.cgImage(spec, size: CGSize(width: 640, height: 360), time: time, beat: time * 2) {
                Image(decorative: image, scale: 1)
                    .resizable()
            } else {
                Color.black
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .background(Color.black)
    }
}

/// 色の選択（6 色と虹）
private struct GeneratorColorRow: View {
    @Binding var selection: GeneratorColor

    var body: some View {
        HStack(spacing: 12) {
            ForEach(GeneratorColor.allCases) { color in
                Button {
                    selection = color
                } label: {
                    swatch(color)
                        .frame(width: 36, height: 36)
                        .overlay {
                            Circle().stroke(selection == color ? Color.accentColor : Color.white.opacity(0.3), lineWidth: selection == color ? 3 : 1)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(color.displayName)
                .accessibilityAddTraits(selection == color ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func swatch(_ color: GeneratorColor) -> some View {
        if color == .rainbow {
            Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
        } else {
            Circle().fill(Color(uiColor: UIColor(ciColor: color.ciColor(time: 0))))
        }
    }
}
