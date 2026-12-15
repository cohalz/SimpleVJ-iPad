import SwiftUI

/// BPM と自動切り替えの操作。
/// 左: BPM の数値、− / ＋、拍の点、TAP、Restart。右: 切り替え方（Stop / Cut / Mix / Half）と SwitchDuration。
struct TempoBar: View {
    @Bindable var tempo: TempoController

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                bpmGroup
                Divider().frame(height: 40)
                switchGroup
            }
            VStack(spacing: 10) {
                bpmGroup
                switchGroup
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private var bpmGroup: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(format: "%.2f", tempo.bpm))
                    .font(.title3.monospacedDigit())
                    .accessibilityLabel("BPM \(Int(tempo.bpm.rounded()))")
                BeatDots(tempo: tempo)
            }
            .frame(width: 84, alignment: .leading)
            Button {
                tempo.nudge(by: -TempoController.bpmStep)
            } label: {
                Image(systemName: "minus")
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("BPM を 1 下げる")
            Button {
                tempo.nudge(by: TempoController.bpmStep)
            } label: {
                Image(systemName: "plus")
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("BPM を 1 上げる")
            TapButton(tempo: tempo)
            Button {
                tempo.restart()
            } label: {
                // 幅が狭いと「Restar / t」と折り返すので、1 行に固定する
                Text("Restart")
                    .lineLimit(1)
                    .fixedSize()
            }
            .buttonStyle(.bordered)
            .accessibilityHint("押した瞬間を 1 拍目にします")
        }
    }

    private var switchGroup: some View {
        HStack(spacing: 12) {
            Picker("切り替え方", selection: $tempo.mode) {
                ForEach(AutoSwitchMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(minWidth: 220)
            Picker("SwitchDuration", selection: $tempo.beatsPerSwitch) {
                ForEach(AutoSwitchPlan.beatsPerSwitchChoices, id: \.self) { beats in
                    Text("\(beats) 拍").tag(beats)
                }
            }
            .pickerStyle(.menu)
            .accessibilityLabel("何拍ごとに切り替えるか")
        }
    }
}

/// TAP ボタン。指が触れた瞬間に叩いたことにする（離したときだとテンポが遅れるため）。
private struct TapButton: View {
    let tempo: TempoController
    @State private var isPressed = false

    var body: some View {
        Text("TAP")
            .font(.headline)
            .frame(width: 64, height: 64)
            .background(Circle().fill(isPressed ? Color.white.opacity(0.35) : Color.white.opacity(0.18)))
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !isPressed else { return }
                        isPressed = true
                        tempo.tap()
                    }
                    .onEnded { _ in
                        isPressed = false
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("TAP")
            .accessibilityHint("拍に合わせて叩くと BPM を設定します")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                tempo.tap()
            }
    }
}

/// 小節の何拍目かを 4 つの点で出す
private struct BeatDots: View {
    let tempo: TempoController

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let beat = tempo.beatInBar(at: context.date.hostTime)
            HStack(spacing: 4) {
                ForEach(1...BeatClock.beatsPerBar, id: \.self) { index in
                    Circle()
                        .fill(index <= beat ? Color.white : Color.white.opacity(0.2))
                        .frame(width: 8, height: 8)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

extension Date {
    /// この Date を CACurrentMediaTime と同じ時計（起動からの秒数）に直す
    var hostTime: TimeInterval {
        CACurrentMediaTime() + timeIntervalSinceNow
    }
}
