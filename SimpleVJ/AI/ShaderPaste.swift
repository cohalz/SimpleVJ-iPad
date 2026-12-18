import Foundation

/// 「貼って動かす」: 別の AI に書いてもらったプログラム（shade を含むファイル全体）を貼り、確かめて動かす
enum ShaderPaste {
    /// 720p で 1 フレームにかけてよい時間（ミリ秒）
    static let maxMilliseconds = ShaderDesigner.maxMilliseconds

    /// 確かめた結果
    struct Outcome: Sendable {
        var spec: ShaderSpec
        /// 1 フレームの時間（720p、ミリ秒）
        var milliseconds: Double
        /// 画面全体がほとんど同じ色か（止めずに注意だけ出す）
        var isFlat: Bool
    }

    // MARK: - お願いの文

    /// 別の AI に貼るお願いの文。`idea` はどんな映像にしたいか（空でもよい）
    static func prompt(idea: String) -> String {
        let trimmed = idea.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = trimmed.isEmpty ? "VJ（クラブの映像）で映える、拍に合わせて動く映像" : trimmed
        return """
        iPad の VJ アプリで動かす、GPU の描画プログラムを Metal Shading Language で書いてください。

        ## 作ってほしい映像
        \(request)

        ## 書くもの
        次の関数を必ず定義してください。画面の 1 点ごとに呼ばれ、その点の色（0〜1 の RGB）を返します。
        必要なら、この関数より前に自分で関数を足してかまいません。

        float3 shade(float2 p, float t, float beat, float pulse, float3 c1, float3 c2, float3 bg, float section)

        - p: 画面の位置。画面の中心が (0, 0)。縦は下端 -1〜上端 1、横は -1.78〜1.78（16:9）
        - t: 経過時間（秒）
        - beat: 曲の拍の位置（1 拍ごとに 1 増える。120 BPM なら 1 秒に 2）
        - pulse: 拍の頭で 1 になり、拍の間に 0 へ弱まる値。拍に合わせて光らせたり大きくしたりするのに使う
        - c1, c2: 利用者が選ぶメインの色 2 つ。色はなるべくこの 2 つを使う
        - bg: 背景の色
        - section: 16 拍ごとに 1 増える番号（展開を変えるのに使える）

        ## 最初から用意されている関数（そのまま使えます。同じ名前の関数は定義しないでください）
        \(helperList)

        ## 決まり（守らないと読み込めません）
        - `#include`、`#define`、`using namespace` は書かない（アプリが用意します）
        - `while` と `do` は使わない。`for` は「for (int i = 0; i < 48; i++)」のように回数を数字で書き、64 回以下にする
        - `constant`、`device`、`texture`、`sampler`、`kernel`、`threadgroup`、`atomic` は使わない（定数は関数の中で float として書く）
        - `[[ ]]` の属性は書かない
        - 全体で 12,000 文字以内
        - 1280×720 で 1 フレームを 8 ミリ秒以内に描ける軽さにする（重い繰り返しを入れ子にしない）
        - 画面の位置 p を使い、場所によって色や明るさが変わる絵にする

        ## 返し方
        説明は書かず、プログラムだけを ```metal で始まるコードブロック 1 つで返してください。
        """
    }

    /// お願いの文に載せる、用意されている関数の一覧（アプリの中の部品から作るので、部品を足してもずれない）
    static var helperList: String {
        var lines: [String] = []
        var pendingComment: String?
        for raw in ShaderTemplate.common.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("//") {
                pendingComment = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                continue
            }
            let isFunction = ["float ", "float2 ", "float3 "].contains { line.hasPrefix($0) } && line.contains("(") && line.contains("{")
            guard isFunction, let brace = line.firstIndex(of: "{") else { continue }
            let signature = line[..<brace].trimmingCharacters(in: .whitespaces)
            lines.append("- \(signature)" + (pendingComment.map { "  // \($0)" } ?? ""))
            pendingComment = nil
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 貼ったプログラム

    /// 貼った文からプログラムを取り出す。コードブロックがあれば最初の 1 つの中身を使い、
    /// アプリが用意する `#include` と `using namespace metal;` の行は取り除く
    static func extractCode(_ text: String) -> String {
        var code = text
        if let fence = text.range(of: "```") {
            let afterFence = text[fence.upperBound...]
            // ```metal のような言葉の名前の行を飛ばす
            let bodyStart = afterFence.firstIndex(of: "\n").map { afterFence.index(after: $0) } ?? afterFence.startIndex
            let body = afterFence[bodyStart...]
            code = String(body.range(of: "```").map { body[..<$0.lowerBound] } ?? body)
        }
        let kept = code.components(separatedBy: "\n").filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return !trimmed.hasPrefix("#include") && trimmed != "using namespace metal;"
        }
        return kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 決まり・読み込み・重さを確かめる。GPU を待つので、画面のスレッドからは呼ばない
    static func run(_ text: String, name: String, primary: GeneratorColor, secondary: GeneratorColor, background: ShaderBackground) throws -> Outcome {
        let code = extractCode(text)
        guard code.range(of: #"float3\s+shade\s*\("#, options: .regularExpression) != nil else {
            throw ShaderError.rejected("float3 shade(float2 p, float t, float beat, float pulse, float3 c1, float3 c2, float3 bg, float section) の関数が見つかりません")
        }
        let spec = ShaderSpec(name: name, code: code, primary: primary, secondary: secondary, mode: .file, background: background)
        let pipeline = try ShaderCompiler.shared.pipeline(for: spec)
        let milliseconds = ShaderRenderer.measure(spec, pipeline: pipeline)
        if milliseconds > maxMilliseconds { throw ShaderError.tooSlow(milliseconds) }
        let isFlat = ShaderRenderer.spatialVariation(spec, pipeline: pipeline) < ShaderDesigner.minVariation
        return Outcome(spec: spec, milliseconds: milliseconds, isFlat: isFlat)
    }

    /// うまく動かなかったときに、元の AI へそのまま貼り返せる文（直してもらうため）
    static func errorReport(_ error: any Error) -> String {
        let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        let problem: String = switch error as? ShaderError {
        case .compileFailed(let detail): detail
        case .rejected(let reason): reason
        default: message
        }
        var report = "このプログラムは iPad で動きませんでした。決まりを守ったまま直して、プログラム全体をもう一度コードブロック 1 つで返してください。\n\n"
        report += "問題:\n\(message)\n"
        let hints = ShaderErrorHints.hints(for: problem, mode: .file)
        if !hints.isEmpty {
            report += "\nヒント:\n" + hints.map { "- \($0)" }.joined(separator: "\n") + "\n"
        }
        if case .tooSlow = error as? ShaderError {
            report += "\n1280×720 で 1 フレーム 8 ミリ秒以内にしてください。繰り返しの回数を減らすか、入れ子の繰り返しをやめてください。\n"
        }
        return report
    }
}
