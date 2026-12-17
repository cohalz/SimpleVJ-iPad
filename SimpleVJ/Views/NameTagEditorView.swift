import SwiftUI

/// 名札の素材の編集画面。上に 16:9 の見本、下にアイコン・名前・フォント・並べ方・大きさ・配置・色を並べる。
/// アイコンはライブラリの画像から選ぶ。
struct NameTagEditorView: View {
    let store: LibraryStore
    let onSave: (NameTagSpec, NameTagIconChange) -> Void
    @State private var spec: NameTagSpec
    @State private var icon: IconSelection
    /// 見本に使うアイコンの画像（選んだ画像を縮めて読んだもの）
    @State private var iconImage: CGImage?
    @Environment(\.dismiss) private var dismiss

    /// `currentIcon` は直す名札が今持っているアイコンのファイル（なければ nil）
    init(store: LibraryStore, initial: NameTagSpec, currentIcon: URL?, onSave: @escaping (NameTagSpec, NameTagIconChange) -> Void) {
        self.store = store
        self.onSave = onSave
        _spec = State(initialValue: initial)
        _icon = State(initialValue: currentIcon.map { .current($0) } ?? .none)
    }

    /// アイコンに選べる、ライブラリの画像
    private var images: [MediaItem] {
        store.items.filter { $0.kind == .image }
    }

    /// 名前もアイコンもない名札は保存しない
    private var canSave: Bool {
        !spec.isNameEmpty || icon != .none
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                NameTagPreview(spec: spec, icon: iconImage)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal)
                    .padding(.top, 8)
                form
            }
            .navigationTitle("名札の素材")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(spec, iconChange)
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
        }
        .preferredColorScheme(.dark)
        .largeSheetIfAvailable()
        .task(id: icon) {
            iconImage = await loadIcon(icon)
        }
    }

    private var form: some View {
        Form {
            Section {
                IconPicker(store: store, images: images, selection: $icon)
                Picker("形", selection: $spec.iconShape) {
                    ForEach(NameTagIconShape.allCases) { shape in
                        Text(shape.displayName).tag(shape)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(icon == .none)
            } header: {
                Text("アイコン")
            } footer: {
                Text(images.isEmpty
                     ? "ライブラリに画像がありません。「カメラロールから追加」で画像を入れると選べます。"
                     : "ライブラリの画像から選びます。選んだ画像は名札用に写すので、元の画像を消しても名札は残ります。")
            }

            Section("名前") {
                TextField("DJ 名", text: $spec.name)
            }

            Section("フォント") {
                FontGrid(selection: $spec.font, sample: spec.name)
            }

            Section("並べ方") {
                Picker("並べ方", selection: $spec.arrangement) {
                    ForEach(NameTagArrangement.allCases) { arrangement in
                        Text(arrangement.displayName).tag(arrangement)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section {
                HStack {
                    Image(systemName: "minus.magnifyingglass")
                        .foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { spec.sizeRatio },
                            set: { spec.sizeRatio = NameTagSpec.clampSize($0) }
                        ),
                        in: NameTagSpec.sizeRange
                    )
                    .accessibilityLabel("名札の大きさ")
                    Image(systemName: "plus.magnifyingglass")
                        .foregroundStyle(.secondary)
                    Text("\(Int((spec.sizeRatio * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .frame(width: 40, alignment: .trailing)
                }
            } header: {
                Text("大きさ")
            } footer: {
                Text("名札の高さを、画面の高さに対する割合で決めます。はみ出すときは入るまで自動で縮めます。")
            }

            Section("配置") {
                PositionGrid(selection: $spec.position)
            }

            Section("文字色") {
                ColorRow(selection: $spec.color)
            }
        }
    }

    /// 保存するときのアイコンの扱い
    private var iconChange: NameTagIconChange {
        switch icon {
        case .none: .remove
        case .current: .keep
        case .library(let item): .copy(store.url(for: item))
        }
    }

    private func loadIcon(_ selection: IconSelection) async -> CGImage? {
        let url: URL? = switch selection {
        case .none: nil
        case .current(let url): url
        case .library(let item): store.url(for: item)
        }
        guard let url else { return nil }
        return await Task.detached(priority: .userInitiated) {
            NameTagRenderer.loadIcon(url: url, maxPixelSize: 512)
        }.value
    }
}

/// 編集中のアイコンの選び方
private enum IconSelection: Hashable {
    case none
    /// 名札が今持っているアイコンのまま
    case current(URL)
    /// ライブラリの画像から選んだ
    case library(MediaItem)
}

/// アイコンの選択。「なし」・今のアイコン・ライブラリの画像を横に並べる
private struct IconPicker: View {
    let store: LibraryStore
    let images: [MediaItem]
    @Binding var selection: IconSelection

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                tile(isSelected: selection == .none) {
                    selection = .none
                } content: {
                    Text("なし")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("アイコンなし")
                if case .current(let url) = selection {
                    tile(isSelected: true) {} content: {
                        CurrentIcon(url: url)
                    }
                    .accessibilityLabel("今のアイコン")
                }
                ForEach(images) { item in
                    tile(isSelected: selection == .library(item)) {
                        selection = .library(item)
                    } content: {
                        LibraryThumbnail(store: store, item: item)
                    }
                    .accessibilityLabel("ライブラリの画像")
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func tile(isSelected: Bool, action: @escaping () -> Void, @ViewBuilder content: () -> some View) -> some View {
        Button(action: action) {
            Color.black
                .frame(width: 64, height: 64)
                .overlay { content() }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(isSelected ? Color.accentColor : .white.opacity(0.2), lineWidth: isSelected ? 3 : 1)
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct LibraryThumbnail: View {
    let store: LibraryStore
    let item: MediaItem
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ProgressView()
            }
        }
        .task(id: item.id) {
            image = await store.thumbnail(for: item)
        }
    }
}

private struct CurrentIcon: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                ProgressView()
            }
        }
        .task(id: url) {
            image = await Task.detached { NameTagRenderer.loadIcon(url: url, maxPixelSize: 160) }.value
        }
    }
}

/// 名札の見本。設定が変わるたびに、実際の描き方（NameTagRenderer）で描き直す
private struct NameTagPreview: View {
    let spec: NameTagSpec
    let icon: CGImage?

    var body: some View {
        GeometryReader { proxy in
            let size = CGSize(width: max(proxy.size.width, 1) * 2, height: max(proxy.size.height, 1) * 2)
            if let image = NameTagRenderer.cgImage(spec, icon: icon, size: size) {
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
