import SwiftUI

/// 操作画面。上からマスター映像のプレビュー、デッキ A/B、エフェクト、素材ライブラリ、ミックス操作を置く。
struct ContentView: View {
    let renderer: Renderer?
    let library: LibraryStore
    let decks: DeckController
    let overlay: OverlayController
    let mix: MixController
    let effects: EffectsController
    let externalDisplay: ExternalDisplayController
    let settings: SettingsController
    let tempo: TempoController

    /// プレビューのドラッグを始めたときのクロスフェーダーの位置
    @State private var dragStartCrossfade: Double?

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 12) {
                preview
                    // iPadOS 26 以降はウィンドウの縦横比が自由に変わるので、プレビューは高さの 40% までにする
                    .frame(maxHeight: geometry.size.height * 0.4)
                DeckPanel(decks: decks, overlay: overlay, library: library)
                EffectPanel(effects: effects)
                LibraryView(store: library, decks: decks, overlay: overlay)
                TempoBar(tempo: tempo)
                MixBar(mix: mix, tempo: tempo)
            }
            .padding()
        }
        .background(Color.black)
        // iOS 27 以降で外部ディスプレイにマスター映像を出すための登録（見えない）
        .background {
            ExternalDisplayAccessory()
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var preview: some View {
        if let renderer {
            OutputPreview(renderer: renderer)
                .aspectRatio(16 / 9, contentMode: .fit)
                // デッキが空で真っ黒でも、出力の範囲が分かるように枠を付ける
                .overlay {
                    Rectangle().stroke(Color.white.opacity(0.25), lineWidth: 1)
                }
                .overlay {
                    crossfadeDragArea
                }
                .overlay(alignment: .topTrailing) {
                    ExternalDisplayBadge(externalDisplay: externalDisplay)
                        .padding(8)
                }
                .overlay(alignment: .topLeading) {
                    SettingsButton(settings: settings)
                        .padding(8)
                }
                .overlay(alignment: .bottomLeading) {
                    if settings.isThrottled {
                        // 端末が熱いため自動でフレームレートを下げていることを知らせる
                        Label("高温のため \(settings.effectiveFrameRate)fps に下げています", systemImage: "thermometer.high")
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.6), in: Capsule())
                            .foregroundStyle(.orange)
                            .padding(8)
                    }
                }
                .frame(maxWidth: .infinity)
        } else {
            Text("この端末では Metal が使えないため、映像を表示できません。")
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// プレビューを左右にドラッグしてクロスフェーダーを動かす（右へ動かすと B に寄る）
    private var crossfadeDragArea: some View {
        GeometryReader { proxy in
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { value in
                            if dragStartCrossfade == nil {
                                // 自動切り替え中なら止めて、いま映っている位置からドラッグを始める
                                mix.prepareManualControl()
                            }
                            let start = dragStartCrossfade ?? mix.crossfade
                            dragStartCrossfade = start
                            mix.crossfade = MixController.crossfade(
                                from: start,
                                dragWidth: value.translation.width,
                                previewWidth: proxy.size.width
                            )
                        }
                        .onEnded { _ in
                            dragStartCrossfade = nil
                        }
                )
        }
        .accessibilityHidden(true)
    }
}

#Preview {
    let renderer = Renderer()
    ContentView(
        renderer: renderer,
        library: LibraryStore(),
        decks: DeckController(renderer: renderer),
        overlay: OverlayController(renderer: renderer),
        mix: MixController(renderer: renderer),
        effects: EffectsController(renderer: renderer),
        externalDisplay: ExternalDisplayController(renderer: renderer),
        settings: SettingsController(renderer: renderer, decks: nil),
        tempo: TempoController(renderer: renderer, mix: nil)
    )
}

/// 外部ディスプレイの接続状態と、Fit/Fill の切り替え。プレビューの右上に出す。
private struct ExternalDisplayBadge: View {
    @Bindable var externalDisplay: ExternalDisplayController

    var body: some View {
        Menu {
            Picker("外部ディスプレイへの収め方", selection: $externalDisplay.scaleMode) {
                ForEach(ScaleMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
        } label: {
            Label(title, systemImage: externalDisplay.isConnected ? "tv.fill" : "tv")
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.black.opacity(0.6), in: Capsule())
                .foregroundStyle(externalDisplay.isConnected ? .green : .secondary)
        }
    }

    private var title: String {
        guard externalDisplay.isConnected, let size = externalDisplay.resolution else {
            return "外部出力なし"
        }
        let mode = externalDisplay.scaleMode == .fit ? "Fit" : "Fill"
        return "外部出力 \(Int(size.width))×\(Int(size.height)) \(mode)"
    }
}
