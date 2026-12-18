import SwiftUI

/// 音の波形の設定画面。上に動く見本、下に種類・色・感度を並べる。
/// 見本はマイクの音で動かす（マイクを使えないときは、見本の音で動かす）
struct WaveformEditorView: View {
    let onSave: (WaveformSpec) -> Void
    @State private var spec: WaveformSpec
    @State private var preview = WaveformPreviewModel()
    @Environment(\.dismiss) private var dismiss

    init(initial: WaveformSpec, onSave: @escaping (WaveformSpec) -> Void) {
        self.onSave = onSave
        _spec = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TimelineView(.animation) { timeline in
                    let time = timeline.date.timeIntervalSinceReferenceDate
                    if let image = preview.image(spec: spec, time: time) {
                        Image(decorative: image, scale: 1)
                            .resizable()
                    } else {
                        Color.black
                    }
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal)
                .padding(.top, 8)
                Text(preview.usesMicrophone ? "マイクの音で動いています" : "マイクを使えないので、見本の音で動いています")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                form
            }
            .navigationTitle("音の波形")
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
        .task { await preview.startMicrophone() }
        .onDisappear { preview.stopMicrophone() }
    }

    private var form: some View {
        Form {
            Section("種類") {
                Picker("種類", selection: $spec.style) {
                    ForEach(WaveformStyle.allCases) { style in
                        Label(style.displayName, systemImage: style.systemImage).tag(style)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Section("色") {
                Picker("色", selection: $spec.color) {
                    ForEach(WaveformColor.allCases) { color in
                        Text(color.displayName).tag(color)
                    }
                }
                .pickerStyle(.segmented)
            }
            Section {
                HStack {
                    Image(systemName: "speaker.wave.1")
                        .foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { log2(spec.sensitivity) },
                            set: { spec.sensitivity = WaveformSpec.clampSensitivity(pow(2, $0)) }
                        ),
                        in: log2(WaveformSpec.sensitivityRange.lowerBound)...log2(WaveformSpec.sensitivityRange.upperBound)
                    )
                    .accessibilityLabel("感度")
                    Image(systemName: "speaker.wave.3")
                        .foregroundStyle(.secondary)
                    Text(String(format: "%.2g 倍", spec.sensitivity))
                        .font(.caption.monospacedDigit())
                        .frame(width: 52, alignment: .trailing)
                }
            } header: {
                Text("感度")
            } footer: {
                Text("会場の音が小さくて波形が動かないときは上げ、大きすぎて振り切れるときは下げます。")
            }
        }
    }
}

/// 設定画面の見本を描く。設定が変わったら描き直す道具を作り直す
@MainActor
@Observable
final class WaveformPreviewModel {
    private(set) var usesMicrophone = false
    @ObservationIgnored private var reservation: AudioReservation?
    @ObservationIgnored private var renderer: WaveformRenderer?

    func startMicrophone() async {
        guard await AVAudioCapture.requestPermission(), let reservation = try? AudioInput.shared.reserve() else {
            usesMicrophone = false
            return
        }
        self.reservation = reservation
        usesMicrophone = true
    }

    func stopMicrophone() {
        reservation = nil
        usesMicrophone = false
    }

    func image(spec: WaveformSpec, time: TimeInterval) -> CGImage? {
        if renderer?.spec != spec {
            renderer = WaveformRenderer(spec: spec, size: CGSize(width: 640, height: 360))
        }
        let audio = usesMicrophone ? AudioInput.shared.latest : SyntheticAudio.snapshot(at: time)
        return renderer?.image(audio: audio, time: time)
    }
}
