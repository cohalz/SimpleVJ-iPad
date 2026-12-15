import QuartzCore
import SwiftUI

/// エフェクトの選択画面。種類ごとの見出しで区切った 3 列のマス目に、
/// 今のコマへ各エフェクトをかけたサムネイルを並べる。タップでチェーンの最後に足して閉じる。
struct EffectPickerView: View {
    let effects: EffectsController
    let target: EffectTarget
    @Environment(\.dismiss) private var dismiss
    @State private var thumbnails: [EffectKind: CGImage] = [:]
    @State private var isLoading = true

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16, pinnedViews: [.sectionHeaders]) {
                    ForEach(EffectCatalog.categories) { category in
                        Section {
                            LazyVGrid(columns: columns, spacing: 10) {
                                ForEach(category.kinds) { kind in
                                    tile(kind)
                                }
                            }
                        } header: {
                            Text(category.name)
                                .font(.headline)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("\(target.displayName) にエフェクトを追加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            await loadThumbnails()
        }
    }

    private func tile(_ kind: EffectKind) -> some View {
        Button {
            effects.add(kind, to: target)
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.black
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        if let image = thumbnails[kind] {
                            Image(decorative: image, scale: 1)
                                .resizable()
                                .scaledToFill()
                        } else if isLoading {
                            ProgressView()
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                Text(kind.displayName)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
            }
            .padding(6)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(kind.displayName) を追加")
    }

    /// 開いた瞬間のコマを取り、裏で各エフェクトのサムネイルを作る
    private func loadThumbnails() async {
        let state = effects.previewSourceState()
        let target = target
        let hostTime = CACurrentMediaTime()
        let made = await Task.detached(priority: .userInitiated) {
            let base = EffectPreviewer.baseImage(from: state, target: target, hostTime: hostTime)
            return EffectPreviewer.thumbnails(base: base)
        }.value
        guard !Task.isCancelled else { return }
        thumbnails = made
        isLoading = false
    }
}
