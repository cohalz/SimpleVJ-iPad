import SwiftUI

/// デッキ A/B とオーバーレイの操作パネル。
/// デッキはタップで選び（ライブラリのタップで読み込む先になる）、取り出しボタン・上スワイプで空にし、
/// スライダーで再生速度を変える。オーバーレイは表示 / 非表示・不透明度・取り出しを操作する。
struct DeckPanel: View {
    let decks: DeckController
    let overlay: OverlayController
    let library: LibraryStore

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                ForEach(DeckID.allCases) { deck in
                    DeckCard(deck: deck, decks: decks, library: library)
                }
            }
            // デッキの横に並べると狭くなるので、オーバーレイは 1 行で下に置く
            OverlayCard(overlay: overlay, library: library)
        }
        .alert(
            "エラー",
            isPresented: Binding(
                get: { overlay.errorMessage != nil },
                set: { if !$0 { overlay.errorMessage = nil } }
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

/// オーバーレイの操作。中身は、ライブラリの長押しメニュー「オーバーレイに読み込む」で入れる。
private struct OverlayCard: View {
    @Bindable var overlay: OverlayController
    let library: LibraryStore
    @State private var thumbnail: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Color.black
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .frame(width: 56)
                    .overlay {
                        if overlay.isLoading {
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
                    .opacity(overlay.isVisible ? 1 : 0.4)
                Text("オーバーレイ")
                    .font(.headline)
                    .lineLimit(1)
                    .fixedSize()
                Button {
                    overlay.isVisible.toggle()
                } label: {
                    Image(systemName: overlay.isVisible ? "eye.fill" : "eye.slash")
                }
                .accessibilityLabel(overlay.isVisible ? "オーバーレイを隠す" : "オーバーレイを表示する")
            }
            HStack(spacing: 6) {
                Image(systemName: "circle.lefthalf.filled")
                    .foregroundStyle(.secondary)
                Slider(value: $overlay.opacity, in: 0...1)
                    .accessibilityLabel("オーバーレイの不透明度")
                Text("\(Int((overlay.opacity * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 40, alignment: .trailing)
            }
            Button {
                overlay.eject()
            } label: {
                Image(systemName: "eject.fill")
            }
            .disabled(overlay.item == nil && !overlay.isLoading)
            .accessibilityLabel("オーバーレイを空にする")
        }
        .padding(10)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .task(id: overlay.item) {
            if let item = overlay.item {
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
    let library: LibraryStore
    @State private var thumbnail: UIImage?

    private var status: DeckStatus { decks.status(of: deck) }
    private var isSelected: Bool { decks.selectedDeck == deck }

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
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(isSelected ? Color.accentColor : .clear, lineWidth: 2)
        }
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture {
            decks.selectedDeck = deck
        }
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
