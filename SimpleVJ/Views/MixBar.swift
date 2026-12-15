import SwiftUI

/// 画面下部のミックス操作。クロスフェーダー、カット切り替え、マスターの明るさ、ブラックアウト。
struct MixBar: View {
    @Bindable var mix: MixController
    let tempo: TempoController

    var body: some View {
        // 横幅が足りないときは 2 段に折り返す（はみ出すと画面全体がずれるため）
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                mixGroup
                Divider().frame(height: 32)
                masterGroup
            }
            VStack(spacing: 10) {
                mixGroup
                masterGroup
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    /// クロスフェーダーとカット
    private var mixGroup: some View {
        HStack(spacing: 16) {
            crossfader
            Button {
                mix.cut()
            } label: {
                Label("カット", systemImage: "arrow.left.arrow.right")
                    .frame(minWidth: 80)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityHint("A と B を一発で切り替えます")
        }
    }

    /// マスターの明るさとブラックアウト
    private var masterGroup: some View {
        HStack(spacing: 16) {
            brightness
            Button {
                mix.toggleBlackout()
            } label: {
                Label(mix.isBlackout ? "ブラックアウト中" : "ブラックアウト", systemImage: "moon.fill")
                    // 文言が変わってもボタンの幅が変わらないよう固定する（画面全体がずれないように）
                    .frame(width: 170)
            }
            .buttonStyle(.borderedProminent)
            .tint(mix.isBlackout ? .red : .gray)
        }
    }

    private var crossfader: some View {
        // 自動切り替え中は、スライダーも自動で動く値を表示する（触ると自動切り替えを止める）
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: tempo.mode == .stop)) { context in
            let value = tempo.mode == .stop ? mix.crossfade : tempo.currentCrossfade(at: context.date.hostTime)
            HStack(spacing: 8) {
                Text("A")
                    .font(.headline)
                    .foregroundStyle(value < 0.5 ? .primary : .secondary)
                Slider(
                    value: Binding(
                        get: { value },
                        set: { mix.setCrossfadeManually($0) }
                    ),
                    in: 0...1
                )
                .accessibilityLabel("クロスフェーダー")
                Text("B")
                    .font(.headline)
                    .foregroundStyle(value > 0.5 ? .primary : .secondary)
            }
        }
        .frame(minWidth: 220)
    }

    private var brightness: some View {
        HStack(spacing: 6) {
            Image(systemName: "sun.max")
                .foregroundStyle(.secondary)
            Slider(value: $mix.masterBrightness, in: 0...1)
                .frame(minWidth: 100, maxWidth: 180)
                .accessibilityLabel("マスターの明るさ")
            Text("\(Int((mix.masterBrightness * 100).rounded()))%")
                .font(.caption.monospacedDigit())
                .frame(width: 40, alignment: .trailing)
        }
    }
}
