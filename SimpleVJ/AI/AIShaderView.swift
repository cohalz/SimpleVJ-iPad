import SwiftUI

/// 雰囲気を言葉で書くと、端末の中の言語モデルが描画のプログラムを書く画面（実験）
struct AIShaderView: View {
    let writer: any ShaderWriting
    let onAdd: (ShaderSpec) -> Void
    @State private var prompt = ""
    @State private var result: ShaderSpec?
    @State private var attempt = 0
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var availability: AIAvailability = .available
    @State private var showsCode = false
    /// 平面か立体か、貼って動かす（.file）か
    @State private var mode: ShaderMode = .body
    /// 「貼って動かす」で動いたプログラム
    @State private var pasted: ShaderSpec?
    @Environment(\.dismiss) private var dismiss

    /// 書き方の例。押すと入力欄に入る（安全確認で止まりやすい言葉は使わない）
    static let examples = ["水面のゆらぎ", "ネオンの波", "宇宙の渦", "オーロラ", "拍で広がる輪"]
    static let solidExamples = ["溶け合う球", "ねじれる柱の列", "回る立方体", "浮かぶドーナツ", "うねる球"]

    var body: some View {
        NavigationStack {
            Form {
                // 貼って動かすタブは Apple Intelligence を使わないので、使えない iPad でも出す
                if mode == .file {
                    Section {
                        modePicker
                    }
                    ShaderPasteSection(result: $pasted)
                } else {
                    aiSections
                }
            }
            .navigationTitle("言葉でプログラムを書かせる")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("ライブラリに追加") {
                        if let current = mode == .file ? pasted : result { onAdd(current) }
                        dismiss()
                    }
                    .disabled((mode == .file ? pasted : result) == nil)
                }
            }
            .onAppear { availability = writer.availability() }
        }
        .preferredColorScheme(.dark)
        .largeSheetIfAvailable()
    }

    private var modePicker: some View {
        Picker("書き方", selection: $mode) {
            Text("平面").tag(ShaderMode.body)
            Text("立体").tag(ShaderMode.solid)
            Text("貼って動かす").tag(ShaderMode.file)
        }
        .pickerStyle(.segmented)
    }

    @ViewBuilder
    private var aiSections: some View {
                if case .unavailable(let message) = availability {
                    Section {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
                Section {
                    modePicker
                    TextField(mode == .solid ? "例: 溶け合う球" : "例: 水面のゆらぎ", text: $prompt, axis: .vertical)
                        .lineLimit(1...3)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(mode == .solid ? Self.solidExamples : Self.examples, id: \.self) { example in
                                Button(example) { prompt = example }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                    Button {
                        Task { await design() }
                    } label: {
                        HStack {
                            if isWorking {
                                ProgressView()
                                Text("書いています（\(attempt) 回目 / 最大 \(ShaderDesigner.maxAttempts) 回）")
                            } else {
                                Text(result == nil ? "書かせる" : "書き直させる（別の案）")
                            }
                        }
                    }
                    .disabled(!canDesign)
                } header: {
                    Text("どんな映像にしますか（実験）")
                } footer: {
                    Text("Apple Intelligence に、GPU で動く描画のプログラムを iPad の中だけで書かせます（通信はしません）。読み込めないときは、エラーを見せて \(ShaderDesigner.maxAttempts) 回まで書き直させます。")
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.orange)
                    }
                }
                if let result {
                    Section(errorMessage == nil ? "できた映像: \(result.name)" : "前にできた映像: \(result.name)") {
                        ShaderPreview(spec: result)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        DisclosureGroup("プログラムを見る", isExpanded: $showsCode) {
                            ShaderCodeView(code: result.code)
                        }
                    }
                }
    }

    private var canDesign: Bool {
        availability == .available && !isWorking && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func design() async {
        isWorking = true
        errorMessage = nil
        attempt = 1
        defer { isWorking = false }
        let designer = ShaderDesigner(writer: writer)
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let mode = mode
        do {
            // 読み込みと重さの確認は GPU を待つので、画面を止めないよう別のスレッドで行う
            result = try await Task.detached(priority: .userInitiated) {
                try await designer.design(text, mode: mode) { number in
                    await MainActor.run { attempt = number }
                }
            }.value
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? AIDesignError.couldNotDesign.errorDescription ?? ""
            errorMessage = Self.failureMessage(message, previous: result)
        }
    }
}

extension AIShaderView {
    /// 書き直しに失敗したときの文。前にできた映像があれば、残っていることを添える（どちらが今の結果か迷わないように）
    nonisolated static func failureMessage(_ message: String, previous: ShaderSpec?) -> String {
        guard let previous else { return message }
        return message + "\n\n前にできた映像「\(previous.name)」はそのまま残っています。下の見本の映像を、ライブラリに追加できます。"
    }
}

/// 動いているプログラムの見本。小さい解像度で、120 BPM で動かす
struct ShaderPreview: View {
    let spec: ShaderSpec
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation) { timeline in
            let time = timeline.date.timeIntervalSince(start)
            if let image = ShaderRenderer.cgImage(spec, size: CGSize(width: 640, height: 360), time: time, beat: time * 2) {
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

/// プログラムの中身を、読むだけの形で出す
struct ShaderCodeView: View {
    let code: String

    var body: some View {
        ScrollView(.horizontal) {
            Text(code)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .padding(.vertical, 4)
        }
    }
}
