import SwiftUI
import UIKit

/// 「貼って動かす」タブの中身。別の AI へのお願いの文（コピーできる）と、返ってきたプログラムを貼って動かす欄
struct ShaderPasteSection: View {
    /// 動いたプログラム（「ライブラリに追加」で使う）
    @Binding var result: ShaderSpec?
    @State private var idea = ""
    @State private var pasted = ""
    @State private var name = "貼ったプログラム"
    @State private var primary: GeneratorColor = .pink
    @State private var secondary: GeneratorColor = .cyan
    @State private var background: ShaderBackground = .black
    @State private var isRunning = false
    @State private var errorReport: String?
    @State private var notice: String?
    @State private var copiedPrompt = false
    @State private var copiedError = false
    @State private var showsPrompt = false

    private var prompt: String { ShaderPaste.prompt(idea: idea) }

    var body: some View {
        Section {
            TextField("どんな映像にしたいか（空でもよい）", text: $idea, axis: .vertical)
                .lineLimit(1...3)
            DisclosureGroup("お願いの文を見る", isExpanded: $showsPrompt) {
                ScrollView {
                    Text(prompt)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 240)
            }
            Button {
                UIPasteboard.general.string = prompt
                copiedPrompt = true
            } label: {
                Label(copiedPrompt ? "コピーしました" : "お願いの文をコピー", systemImage: copiedPrompt ? "checkmark" : "doc.on.doc")
            }
            .onChange(of: idea) { copiedPrompt = false }
        } header: {
            Text("1. 別の AI に頼む")
        } footer: {
            Text("この文を ChatGPT・Claude・Gemini などに貼ると、このアプリで動くプログラムを書いてもらえます。")
        }

        Section {
            TextEditor(text: $pasted)
                .font(.system(.caption, design: .monospaced))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .frame(minHeight: 160)
                .overlay(alignment: .topLeading) {
                    if pasted.isEmpty {
                        Text("返ってきたプログラムを、ここに貼ります（```metal の印ごと貼ってかまいません）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 8)
                            .padding(.leading, 4)
                            .allowsHitTesting(false)
                    }
                }
            HStack {
                Button {
                    if let text = UIPasteboard.general.string { pasted = text }
                } label: {
                    Label("ペースト", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(.bordered)
                Spacer()
                Button {
                    Task { await run() }
                } label: {
                    if isRunning {
                        ProgressView()
                    } else {
                        Label("動かす", systemImage: "play.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isRunning || pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } header: {
            Text("2. 返ってきたプログラムを貼って動かす")
        }

        if let errorReport {
            Section {
                Text(errorReport)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
                Button {
                    UIPasteboard.general.string = errorReport
                    copiedError = true
                } label: {
                    Label(copiedError ? "コピーしました" : "エラーをコピー（元の AI に貼り返す）", systemImage: copiedError ? "checkmark" : "doc.on.doc")
                }
            } header: {
                Text("動きませんでした")
            }
        }

        if let result {
            Section {
                if let notice {
                    Text(notice).font(.caption).foregroundStyle(.secondary)
                }
                ShaderPreview(spec: result)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                TextField("名前", text: $name)
                GeneratorColorRow(selection: $primary)
                GeneratorColorRow(selection: $secondary)
                Picker("背景", selection: $background) {
                    ForEach(ShaderBackground.allCases, id: \.self) { background in
                        Text(background.displayName).tag(background)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("3. 動いた映像（名前・色・背景を選んで、ライブラリに追加）")
            }
            // 名前・色・背景は、確かめ直さずに見本と追加するものへ反映する
            .onChange(of: name) { applySettings() }
            .onChange(of: primary) { applySettings() }
            .onChange(of: secondary) { applySettings() }
            .onChange(of: background) { applySettings() }
        }
    }

    private func applySettings() {
        guard var spec = result else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        spec.name = trimmed.isEmpty ? "貼ったプログラム" : trimmed
        spec.primary = primary
        spec.secondary = secondary
        spec.background = background
        result = spec
    }

    private func run() async {
        isRunning = true
        errorReport = nil
        copiedError = false
        defer { isRunning = false }
        let text = pasted
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "貼ったプログラム" : name
        let (primary, secondary, background) = (primary, secondary, background)
        do {
            // 読み込みと重さの確認は GPU を待つので、画面を止めないよう別のスレッドで行う
            let outcome = try await Task.detached(priority: .userInitiated) {
                try ShaderPaste.run(text, name: name, primary: primary, secondary: secondary, background: background)
            }.value
            result = outcome.spec
            notice = String(format: "720p で 1 フレーム %.1f ms。", outcome.milliseconds)
                + (outcome.isFlat ? "画面の場所による変化がほとんどありません（意図どおりなら、そのまま使えます）。" : "")
        } catch {
            errorReport = ShaderPaste.errorReport(error)
            DiagnosticLog.write("貼ったプログラムが動かなかった: \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
        }
    }
}
