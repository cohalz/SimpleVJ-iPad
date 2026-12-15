import SwiftUI

/// 文字の素材の編集画面。上に 16:9 の見本、下に文字・フォント・大きさ・配置・色を並べる。
struct TextEditorView: View {
    let onSave: (TextSpec) -> Void
    @State private var spec: TextSpec
    @Environment(\.dismiss) private var dismiss

    init(initial: TextSpec, onSave: @escaping (TextSpec) -> Void) {
        self.onSave = onSave
        _spec = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 下の項目までスクロールしても変化が見えるよう、見本はフォームの外に固定する
                TextPreview(spec: spec)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal)
                    .padding(.top, 8)
                form
            }
            .navigationTitle("文字の素材")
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
                    .disabled(spec.isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
        .largeSheetIfAvailable()
    }

    private var form: some View {
            Form {
                Section("文字") {
                    TextField("表示する文字（改行できます）", text: $spec.text, axis: .vertical)
                        .lineLimit(1...6)
                }

                Section("フォント") {
                    FontGrid(selection: $spec.font, sample: spec.text)
                }

                Section {
                    HStack {
                        Image(systemName: "textformat.size.smaller")
                            .foregroundStyle(.secondary)
                        Slider(
                            value: Binding(
                                get: { spec.sizeRatio },
                                set: { spec.sizeRatio = TextSpec.clampSize($0) }
                            ),
                            in: TextSpec.sizeRange
                        )
                        .accessibilityLabel("文字の大きさ")
                        Image(systemName: "textformat.size.larger")
                            .foregroundStyle(.secondary)
                        Text("\(Int((spec.sizeRatio * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .frame(width: 40, alignment: .trailing)
                    }
                } header: {
                    Text("大きさ")
                } footer: {
                    Text("文字の高さを、画面の高さに対する割合で決めます。はみ出すときは入るまで自動で縮めます。")
                }

                Section("配置") {
                    PositionGrid(selection: $spec.position)
                }

                Section("文字色") {
                    ColorRow(selection: $spec.color)
                }
            }
    }
}

/// 見本。設定が変わるたびに、実際の描き方（TextRenderer）で描き直す。
private struct TextPreview: View {
    let spec: TextSpec
    @State private var image: UIImage?

    var body: some View {
        Color.black
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                }
            }
            .task(id: spec) {
                // 640x360 で描けば見本には十分（文字の位置と大きさの比率は本番と同じ）
                let spec = spec
                let rendered = await Task.detached(priority: .userInitiated) {
                    TextRenderer.cgImage(spec, size: CGSize(width: 640, height: 360))
                }.value
                // 入力が続けて変わると前の描き直しは打ち切られるが、裏の描画は最後まで走る。
                // 打ち切られた分の結果で新しい見本を上書きしないよう、ここで捨てる
                guard !Task.isCancelled else { return }
                image = rendered.map { UIImage(cgImage: $0) }
            }
            .accessibilityLabel("見本")
    }
}

/// 3×3 の配置の選択
private struct PositionGrid: View {
    @Binding var selection: TextPosition

    private let rows: [[TextPosition]] = [
        [.topLeading, .top, .topTrailing],
        [.leading, .center, .trailing],
        [.bottomLeading, .bottom, .bottomTrailing],
    ]

    var body: some View {
        VStack(spacing: 6) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(row) { position in
                        Button {
                            selection = position
                        } label: {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(selection == position ? Color.accentColor : Color.white.opacity(0.12))
                                .frame(width: 56, height: 32)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Self.name(position))
                        .accessibilityAddTraits(selection == position ? .isSelected : [])
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private static func name(_ position: TextPosition) -> String {
        let vertical = switch position.vertical {
        case 0: "上"
        case 1: "下"
        default: "中央"
        }
        let horizontal = switch position.horizontal {
        case 0: "左"
        case 1: "右"
        default: "中央"
        }
        return vertical == horizontal ? "中央" : "\(vertical)・\(horizontal)"
    }
}

/// 文字色の選択
private struct ColorRow: View {
    @Binding var selection: TextColor

    var body: some View {
        HStack(spacing: 12) {
            ForEach(TextColor.allCases) { color in
                Button {
                    selection = color
                } label: {
                    Circle()
                        .fill(Color(color.uiColor))
                        .frame(width: 32, height: 32)
                        .overlay {
                            Circle().stroke(Color.white.opacity(0.5), lineWidth: 1)
                        }
                        .overlay {
                            if selection == color {
                                Circle().stroke(Color.accentColor, lineWidth: 3).padding(-4)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(color.displayName)
                .accessibilityAddTraits(selection == color ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

private extension View {
    /// 見本と項目が一度に見えるよう、iPadOS 18 以降では大きいシートで開く（17 では既定の大きさ）
    @ViewBuilder
    func largeSheetIfAvailable() -> some View {
        if #available(iOS 18.0, *) {
            presentationSizing(.page)
        } else {
            self
        }
    }
}

/// フォントの選択。マスごとに、入力中の文字をそのフォントで表示して比べられるようにする。
private struct FontGrid: View {
    @Binding var selection: TextFont
    let sample: String

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 8)]

    /// 見本に出す文字。入力中の文字の 1 行目、空なら英字と日本語を混ぜた見本
    private var previewText: String {
        let firstLine = sample.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        return firstLine.isEmpty ? "VJ あア 123" : firstLine
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(TextFont.allCases) { font in
                Button {
                    selection = font
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(previewText)
                            .font(Font(font.uiFont(size: 22)))
                            .lineLimit(1)
                            .minimumScaleFactor(0.4)
                            // Zapfino のように背の高いフォントでもマスの高さをそろえる
                            .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36, alignment: .leading)
                            .clipped()
                        Text(font.displayName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(8)
                    .background(Color.white.opacity(selection == font ? 0.18 : 0.06), in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(selection == font ? Color.accentColor : .clear, lineWidth: 2)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(font.displayName)
                .accessibilityAddTraits(selection == font ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}
