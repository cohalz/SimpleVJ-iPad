import SwiftUI

/// 雰囲気を言葉で書くと、端末の中の言語モデルがジェネレーターの設定を作る画面
struct AIGeneratorView: View {
    let designer: any GeneratorDesigning
    let onAdd: (GeneratorSpec) -> Void
    @State private var prompt = ""
    @State private var result: GeneratorSpec?
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var availability: AIAvailability = .available
    @Environment(\.dismiss) private var dismiss

    /// 書き方の例。押すと入力欄に入る
    static let examples = ["夜の街、ネオン、速め", "宇宙をゆっくり漂う", "テクノ、白黒", "夕暮れのビーチ"]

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
                    TextField("例: 夜の街、ネオン、速め", text: $prompt, axis: .vertical)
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
                            Text(result == nil ? "作る" : "作り直す")
                        }
                    }
                    .disabled(!canDesign)
                } header: {
                    Text("どんな映像にしますか")
                } footer: {
                    Text("Apple Intelligence を使い、iPad の中だけで作ります（通信はしません）。")
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.orange)
                    }
                }
                if let result {
                    Section("できた映像") {
                        GeneratorPreview(spec: result)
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
            errorMessage = (error as? LocalizedError)?.errorDescription ?? GeneratorDesignError.couldNotDesign.errorDescription
        }
    }

    /// 作った設定を 1 行で説明する（例: 「レーザー・ピンクと水色・速さ 70%・拍に合わせる」）
    nonisolated static func summary(_ spec: GeneratorSpec) -> String {
        [
            spec.pattern.displayName,
            "\(spec.primary.displayName)と\(spec.secondary.displayName)",
            "速さ \(Int((spec.speed * 100).rounded()))%",
            spec.beatSync ? "拍に合わせる" : "拍に合わせない",
        ].joined(separator: "・")
    }
}
