import PhotosUI
import SwiftUI

/// 素材ライブラリの一覧。カメラロールからの追加、タップで選択中のデッキへの読み込み、
/// 長押しメニューからの削除ができる。
struct LibraryView: View {
    let store: LibraryStore
    let decks: DeckController
    @State private var pickerSelection: [PhotosPickerItem] = []

    private let columns = [GridItem(.adaptive(minimum: 120, maximum: 180), spacing: 8)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if store.items.isEmpty {
                emptyMessage
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(store.items) { item in
                            LibraryCell(item: item, store: store)
                                .onTapGesture {
                                    Task { await decks.load(item, url: store.url(for: item)) }
                                }
                                .contextMenu {
                                    ForEach(DeckID.allCases) { deck in
                                        Button {
                                            Task { await decks.load(item, url: store.url(for: item), into: deck) }
                                        } label: {
                                            Label("デッキ \(deck.rawValue) に読み込む", systemImage: "play.rectangle")
                                        }
                                    }
                                    Button(role: .destructive) {
                                        // 再生中のファイルを消さないよう、先にデッキから外す
                                        decks.ejectDecks(using: item)
                                        store.delete(item)
                                    } label: {
                                        Label("ライブラリから削除", systemImage: "trash")
                                    }
                                }
                        }
                    }
                }
            }
        }
        .onChange(of: pickerSelection) { _, selection in
            guard !selection.isEmpty else { return }
            pickerSelection = []
            Task { await store.importPicked(selection) }
        }
        .alert(
            "エラー",
            isPresented: Binding(
                get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } }
            ),
            presenting: store.errorMessage
        ) { _ in
            Button("OK") {}
        } message: { message in
            Text(message)
        }
    }

    private var header: some View {
        HStack {
            Text("ライブラリ")
                .font(.headline)
            Text("\(store.items.count) 件")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            if store.importingCount > 0 {
                ProgressView()
                Text("取り込み中（残り \(store.importingCount) 件）")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            PhotosPicker(
                selection: $pickerSelection,
                matching: .any(of: [.videos, .images]),
                // 書き出し直さずに元のファイルのまま受け取る（HEVC の変換待ちをなくす）
                preferredItemEncoding: .current
            ) {
                Label("カメラロールから追加", systemImage: "plus")
            }
        }
    }

    private var emptyMessage: some View {
        Text("「カメラロールから追加」で、動画や画像を素材として取り込みます。")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// ライブラリの 1 マス
private struct LibraryCell: View {
    let item: MediaItem
    let store: LibraryStore
    @State private var thumbnail: UIImage?

    var body: some View {
        Color.gray.opacity(0.3)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                }
            }
            .overlay(alignment: .bottomTrailing) {
                badge
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .task(id: item.id) {
                thumbnail = await store.thumbnail(for: item)
            }
            .accessibilityLabel(item.kind == .video ? "動画" : "画像")
    }

    @ViewBuilder
    private var badge: some View {
        let text: String? = switch item.kind {
        case .video: item.duration.map(Self.format) ?? "動画"
        case .image: nil
        }
        if let text {
            Text(text)
                .font(.caption2.monospacedDigit())
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 3))
                .foregroundStyle(.white)
                .padding(4)
        }
    }

    private static func format(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
