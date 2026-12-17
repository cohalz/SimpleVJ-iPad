import SwiftUI

/// デッキ A/B とオーバーレイ（レイヤー 1〜3）の操作パネル。
/// デッキとオーバーレイはタップで選び（ライブラリのタップで読み込む先になる）、ライブラリの素材をドラッグして落としても入る。
/// デッキは取り出しボタン・上スワイプで空にし、スライダーで再生速度を変える。オーバーレイは表示 / 非表示・不透明度・取り出しを操作する。
struct DeckPanel: View {
    let decks: DeckController
    let overlay: OverlayLayers
    let library: LibraryStore

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                ForEach(DeckID.allCases) { deck in
                    DeckCard(deck: deck, decks: decks, overlay: overlay, library: library)
                }
            }
            // デッキの横に並べると狭くなるので、オーバーレイは 1 行で下に置く
            OverlayCard(overlays: overlay, decks: decks, library: library)
        }
        .alert(
            "エラー",
            isPresented: Binding(
                get: { overlay.errorMessage != nil },
                set: { if !$0 { overlay.clearErrors() } }
            ),
            presenting: overlay.errorMessage
        ) { _ in
            Button("OK") {}
        } message: { message in
            Text(message)
        }
        .alert(
            "エラー",
            isPresented: Binding(
                get: { decks.errorMessage != nil },
                set: { if !$0 { decks.errorMessage = nil } }
            ),
            presenting: decks.errorMessage
        ) { _ in
            Button("OK") {}
        } message: { message in
            Text(message)
        }
    }
}

/// オーバーレイのレイヤー 1〜3 の操作。サムネイルをタップするとそのレイヤーを選んで読み込み先にし、
/// ライブラリの素材をタップすると入る。素材をサムネイルの上に落とすとそのレイヤーに、行のほかの所に落とすと選んでいるレイヤーに入る。
/// 表示 / 非表示・不透明度・取り出しは、選んでいるレイヤーに効く。
private struct OverlayCard: View {
    let overlays: OverlayLayers
    let decks: DeckController
    let library: LibraryStore
    /// 素材をドラッグして、この行の上に重ねているか
    @State private var isDropTarget = false

    /// 読み込み先がオーバーレイのレイヤーのどれかか
    private var isLoadTarget: Bool {
        if case .overlay = decks.loadTarget { return true }
        return false
    }

    var body: some View {
        @Bindable var current = overlays.current
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(overlays.layers, id: \.layer) { layer in
                    LayerThumbnail(
                        layer: layer,
                        isSelected: overlays.selected == layer.layer,
                        library: library
                    ) {
                        select(layer.layer)
                    } onDrop: { id in
                        select(layer.layer)
                        Task { await MaterialLoader.load(id: id, into: .overlay(layer.layer), library: library, decks: decks, overlay: overlays) }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("レイヤー \(overlays.selected + 1)")
                    .font(.headline)
                    .lineLimit(1)
                    .fixedSize()
                if isLoadTarget {
                    // 空のときは、どうすれば入るかも出す
                    Text(current.item == nil && !current.isLoading ? "読み込み先・素材をタップ" : "読み込み先")
                        .font(.caption2)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor, in: Capsule())
                }
            }
            Button {
                current.isVisible.toggle()
            } label: {
                Image(systemName: current.isVisible ? "eye.fill" : "eye.slash")
            }
            .accessibilityLabel(current.isVisible ? "レイヤー \(overlays.selected + 1) を隠す" : "レイヤー \(overlays.selected + 1) を表示する")
            HStack(spacing: 6) {
                Image(systemName: "circle.lefthalf.filled")
                    .foregroundStyle(.secondary)
                Slider(value: $current.opacity, in: 0...1)
                    .accessibilityLabel("レイヤー \(overlays.selected + 1) の不透明度")
                Text("\(Int((current.opacity * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 40, alignment: .trailing)
            }
            Button {
                current.eject()
            } label: {
                Image(systemName: "eject.fill")
            }
            .disabled(current.item == nil && !current.isLoading)
            .accessibilityLabel("レイヤー \(overlays.selected + 1) を空にする")
        }
        .padding(10)
        .background(Color.white.opacity(isDropTarget ? 0.25 : 0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(isLoadTarget || isDropTarget ? Color.accentColor : .clear, lineWidth: 2)
        }
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture {
            select(overlays.selected)
        }
        // ドラッグで落とした素材は、読み込み先を変えずに選んでいるレイヤーへ入れる
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, library.item(withID: id) != nil else { return false }
            let layer = overlays.selected
            Task { await MaterialLoader.load(id: id, into: .overlay(layer), library: library, decks: decks, overlay: overlays) }
            return true
        } isTargeted: { isDropTarget = $0 }
    }

    /// レイヤーを選び、読み込み先にする
    private func select(_ layer: Int) {
        overlays.selected = layer
        decks.loadTarget = .overlay(layer)
    }
}

/// オーバーレイのレイヤー 1 枚のサムネイル。隠しているレイヤーは薄く出す
private struct LayerThumbnail: View {
    let layer: OverlayController
    let isSelected: Bool
    let library: LibraryStore
    let onTap: () -> Void
    let onDrop: (String) -> Void
    @State private var thumbnail: UIImage?
    @State private var isDropTarget = false

    var body: some View {
        Color.black
            .aspectRatio(16 / 9, contentMode: .fit)
            .frame(width: 56)
            .overlay {
                if layer.isLoading {
                    ProgressView()
                } else if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                } else {
                    Text("空")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .opacity(layer.isVisible ? 1 : 0.4)
            .overlay(alignment: .topLeading) {
                Text("\(layer.layer + 1)")
                    .font(.caption2.bold())
                    .padding(.horizontal, 4)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 3))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .stroke(isSelected || isDropTarget ? Color.accentColor : .white.opacity(0.2), lineWidth: isSelected || isDropTarget ? 2 : 1)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("レイヤー \(layer.layer + 1)")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .dropDestination(for: String.self) { ids, _ in
                guard let id = ids.first, library.item(withID: id) != nil else { return false }
                onDrop(id)
                return true
            } isTargeted: { isDropTarget = $0 }
            .task(id: layer.item) {
                if let item = layer.item {
                    let image = await library.thumbnail(for: item)
                    guard !Task.isCancelled else { return }
                    thumbnail = image
                } else {
                    thumbnail = nil
                }
            }
    }
}

private struct DeckCard: View {
    let deck: DeckID
    let decks: DeckController
    let overlay: OverlayLayers
    let library: LibraryStore
    @State private var thumbnail: UIImage?
    /// 素材をドラッグして、このカードの上に重ねているか
    @State private var isDropTarget = false

    private var status: DeckStatus { decks.status(of: deck) }
    private var isSelected: Bool { decks.loadTarget == .deck(deck) }

    var body: some View {
        HStack(spacing: 10) {
            preview
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("デッキ \(deck.rawValue)")
                        .font(.headline)
                    if isSelected {
                        Text("読み込み先")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor, in: Capsule())
                    }
                    Spacer()
                    Button {
                        decks.eject(deck)
                    } label: {
                        Label("取り出す", systemImage: "eject.fill")
                            .labelStyle(.iconOnly)
                    }
                    .disabled(status.item == nil && !status.isLoading)
                    .accessibilityLabel("デッキ \(deck.rawValue) を空にする")
                }
                speedControl
                    .disabled(status.item?.kind != .video)
            }
        }
        .padding(10)
        .background(Color.white.opacity(isDropTarget ? 0.25 : 0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(isSelected || isDropTarget ? Color.accentColor : .clear, lineWidth: 2)
        }
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture {
            decks.selectedDeck = deck
        }
        // ドラッグで落とした素材は、読み込み先を変えずにこのデッキへ入れる
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, library.item(withID: id) != nil else { return false }
            Task { await MaterialLoader.load(id: id, into: .deck(deck), library: library, decks: decks, overlay: overlay) }
            return true
        } isTargeted: { isDropTarget = $0 }
        // 上にスワイプして取り出す
        .gesture(
            DragGesture(minimumDistance: 30)
                .onEnded { value in
                    if value.translation.height < -60, abs(value.translation.width) < 80 {
                        decks.eject(deck)
                    }
                }
        )
        .task(id: status.item) {
            if let item = status.item {
                let image = await library.thumbnail(for: item)
                // 待っている間に別の素材に替わっていたら、古いサムネイルは使わない
                guard !Task.isCancelled else { return }
                thumbnail = image
            } else {
                thumbnail = nil
            }
        }
    }

    private var preview: some View {
        Color.black
            .aspectRatio(16 / 9, contentMode: .fit)
            .frame(width: 120)
            .overlay {
                if status.isLoading {
                    ProgressView()
                } else if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                } else {
                    Text("空")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var speedControl: some View {
        HStack(spacing: 6) {
            Image(systemName: "speedometer")
                .foregroundStyle(.secondary)
            Slider(
                value: Binding(
                    get: { status.speed },
                    set: { decks.setSpeed($0, for: deck) }
                ),
                in: VideoSource.speedRange,
                step: 0.05
            )
            // ダブルタップで 1 倍に戻す
            Text(String(format: "%.2fx", status.speed))
                .font(.caption.monospacedDigit())
                .frame(width: 46, alignment: .trailing)
                .onTapGesture(count: 2) {
                    decks.setSpeed(1, for: deck)
                }
        }
    }
}
