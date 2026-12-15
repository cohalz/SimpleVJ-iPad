import SwiftUI

/// 雰囲気を言葉で書くと、端末の中の言語モデルがシーン（図形と動きの組み合わせ）を作る画面
struct AISceneView: View {
    let designer: any SceneDesigning
    let onAdd: (SceneSpec) -> Void
    @State private var prompt = ""
    @State private var result: SceneSpec?
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var availability: AIAvailability = .available
    @Environment(\.dismiss) private var dismiss

    /// 書き方の例。押すと入力欄に入る（安全確認で止まりやすい言葉は使わない）
    static let examples = ["夜のクラブ、ネオン", "宇宙をゆっくり漂う", "テクノ、白黒", "夕暮れのビーチ", "レトロゲーム風"]

    var body: some View {
        NavigationStack {
            Form {
                if case .unavailable(let message) = availability {
                    Section {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
                Section {
                    TextField("例: 夜のクラブ、ネオン", text: $prompt, axis: .vertical)
                        .lineLimit(1...3)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(Self.examples, id: \.self) { example in
                                Button(example) { prompt = example }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                    Button {
                        Task { await design() }
                    } label: {
                        HStack {
                            if isWorking { ProgressView() }
                            Text(result == nil ? "作る" : "作り直す（別の案）")
                        }
                    }
                    .disabled(!canDesign)
                } header: {
                    Text("どんな映像にしますか")
                } footer: {
                    Text("Apple Intelligence を使い、iPad の中だけで作ります（通信はしません）。図形と動きを組み合わせるので、作るたびに違う映像になります。")
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.orange)
                    }
                }
                if let result {
                    Section("できた映像") {
                        ScenePreview(spec: result)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        Text(Self.summary(result))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("言葉で動画を作る")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("ライブラリに追加") {
                        if let result { onAdd(result) }
                        dismiss()
                    }
                    .disabled(result == nil)
                }
            }
            .onAppear { availability = designer.availability() }
        }
        .preferredColorScheme(.dark)
        .largeSheetIfAvailable()
    }

    private var canDesign: Bool {
        availability == .available && !isWorking && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func design() async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            result = try await designer.design(prompt.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? AIDesignError.couldNotDesign.errorDescription
        }
    }

    /// 作ったシーンを 1 行で説明する（例: 「ネオンの輪・層 2 枚・図形 36 個（輪、光の粒）」）
    nonisolated static func summary(_ spec: SceneSpec) -> String {
        let total = spec.layers.reduce(0) { $0 + $1.count }
        let shapes = spec.layers.map { shapeName($0.shape) }.joined(separator: "、")
        return "\(spec.name)・層 \(spec.layers.count) 枚・図形 \(total) 個（\(shapes)）"
    }

    nonisolated static func shapeName(_ shape: SceneShape) -> String {
        switch shape {
        case .circle: "円"
        case .ring: "輪"
        case .line: "線"
        case .triangle: "三角"
        case .square: "四角"
        case .hexagon: "六角形"
        case .star: "星"
        case .dot: "光の粒"
        }
    }
}

/// 動いているシーンの見本。小さい解像度で、120 BPM で動かす
struct ScenePreview: View {
    let spec: SceneSpec
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation) { timeline in
            let time = timeline.date.timeIntervalSince(start)
            if let image = SceneRenderer.cgImage(spec, size: CGSize(width: 640, height: 360), time: time, beat: time * 2) {
                Image(decorative: image, scale: 1)
                    .resizable()
            } else {
                Color.black
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .background(Color.black)
    }
}
