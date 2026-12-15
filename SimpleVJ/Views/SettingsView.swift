import SwiftUI

/// 設定ボタン。押すと設定のポップオーバーを開く。プレビューの左上に置く。
struct SettingsButton: View {
    let settings: SettingsController
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Label("設定", systemImage: "gearshape")
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.black.opacity(0.6), in: Capsule())
        }
        .popover(isPresented: $isPresented) {
            SettingsView(settings: settings)
                // ポップオーバーは中身の大きさを決めないと低くなり、音量の行が切れるので固定する
                .frame(width: 380, height: 480)
        }
    }
}

struct SettingsView: View {
    @Bindable var settings: SettingsController

    var body: some View {
        Form {
            Section {
                Picker("処理解像度", selection: $settings.resolution) {
                    Text("720p").tag(ProcessingResolution.hd720)
                    Text("1080p").tag(ProcessingResolution.hd1080)
                }
                .pickerStyle(.segmented)
                Picker("フレームレート", selection: $settings.frameRate) {
                    ForEach(SettingsController.frameRates, id: \.self) { rate in
                        Text("\(rate) fps").tag(rate)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("映像")
            } footer: {
                Text("1080p・60fps は負荷が高くなります。端末が熱くなったり、映像がカクついたりするときは 720p・30fps にしてください。解像度を変えると、デッキの素材を読み込み直します。")
            }

            Section("素材の音声") {
                Toggle("音声を出す", isOn: $settings.audioEnabled)
                HStack {
                    Image(systemName: "speaker.fill")
                        .foregroundStyle(.secondary)
                    Slider(value: $settings.audioVolume, in: 0...1)
                        .accessibilityLabel("音量")
                    Text("\(Int((settings.audioVolume * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .frame(width: 44, alignment: .trailing)
                }
                .disabled(!settings.audioEnabled)
            }
        }
    }
}
