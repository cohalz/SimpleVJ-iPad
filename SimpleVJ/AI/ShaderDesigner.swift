import Foundation
import FoundationModels

/// AI が書いた 1 回分のプログラム
struct ShaderDraft: Equatable, Sendable {
    var name: String
    var code: String
    var primary: GeneratorColor
    var secondary: GeneratorColor
}

/// 頼みごとの文から、プログラムを書く（本物は端末の中の言語モデル。テストでは差し替える）
protocol ShaderWriting: Sendable {
    func availability() -> AIAvailability
    /// `mode` は平面（shade の中身）か立体（map の中身）
    func write(_ request: String, mode: ShaderMode) async throws -> ShaderDraft
}

enum ShaderDesignError: LocalizedError, Equatable {
    /// 書き直しても読み込めるプログラムにならなかった（最後の理由）
    case gaveUp(String)

    var errorDescription: String? {
        switch self {
        case .gaveUp(let reason):
            "\(ShaderDesigner.maxAttempts) 回書き直しましたが、使えるプログラムになりませんでした（最後の理由: \(reason)）。言い方を変えて試してください。"
        }
    }
}

/// AI にプログラムを書かせ、検査・読み込み・重さを確かめる。だめなら理由を見せて書き直させる
struct ShaderDesigner: Sendable {
    static let maxAttempts = 3
    /// 1 フレームの上限（ミリ秒）
    static let maxMilliseconds = 8.0
    /// 画面の場所による明るさのばらつきの下限。これより小さいと、画面全体がほぼ同じ色
    static let minVariation = 0.04

    let writer: any ShaderWriting
    /// 使えるか確かめる（検査・読み込み・重さ）。だめなら ShaderError
    let check: @Sendable (ShaderSpec) throws -> Void

    init(writer: any ShaderWriting, check: @escaping @Sendable (ShaderSpec) throws -> Void = ShaderDesigner.checkOnGPU) {
        self.writer = writer
        self.check = check
    }

    /// 本物の確かめ方。読み込んで、場所で色が変わる絵になっているかと、720p で重すぎないかを測る
    @Sendable static func checkOnGPU(_ spec: ShaderSpec) throws {
        let pipeline = try ShaderCompiler.shared.pipeline(for: spec)
        if ShaderRenderer.spatialVariation(spec, pipeline: pipeline) < minVariation { throw ShaderError.flat }
        let milliseconds = ShaderRenderer.measure(spec, pipeline: pipeline)
        if milliseconds > maxMilliseconds { throw ShaderError.tooSlow(milliseconds) }
    }

    /// `attempt` には何回目を書いているかを知らせる（画面に出すため）
    func design(_ prompt: String, mode: ShaderMode = .body, attempt: @Sendable (Int) async -> Void = { _ in }) async throws -> ShaderSpec {
        var request = prompt
        var lastProblem = ""
        for number in 1...Self.maxAttempts {
            await attempt(number)
            let draft = try await writer.write(request, mode: mode)
            // くり返しやすい間違いは、読み込む前にアプリが直す
            // 立体は背景が暗いほうが形が映えるので、紫にする（あとで設定画面で変えられる）
            let spec = ShaderSpec(name: draft.name, code: ShaderCodeCleaner.clean(draft.code, mode: mode), primary: draft.primary, secondary: draft.secondary,
                                  mode: mode, background: mode == .solid ? .purple : .black)
            do {
                try check(spec)
                return spec
            } catch let error as ShaderError {
                lastProblem = error.errorDescription ?? "\(error)"
                DiagnosticLog.write("AI のプログラムが使えなかった（\(number) 回目）: \(lastProblem)")
                // 英語のエラーだけでは同じ間違いをくり返すので、よくあるエラーには日本語のヒントを添える
                request = Self.fixRequest(prompt: prompt, code: draft.code, problem: lastProblem, mode: mode,
                                          hints: ShaderErrorHints.hints(for: lastProblem, mode: mode))
            }
        }
        throw ShaderDesignError.gaveUp(lastProblem)
    }

    /// 書き直しを頼む文。前のプログラムと、使えなかった理由を見せる
    static func fixRequest(prompt: String, code: String, problem: String, mode: ShaderMode = .body, hints: [String] = []) -> String {
        let hintText = hints.isEmpty ? "" : "\nヒント:\n" + hints.map { "- " + $0 }.joined(separator: "\n") + "\n"
        return """
        「\(prompt)」の映像のプログラムを書いてください。
        前に書いたプログラムは使えませんでした。理由:
        \(problem)
        \(hintText)
        前に書いたプログラム:
        \(code)

        理由のところを直した、\(mode == .solid ? "map" : "shade") の中身の全体を書き直してください。
        """
    }
}

/// iPadOS 26 より前の iPad で使う
struct UnsupportedShaderWriter: ShaderWriting {
    func availability() -> AIAvailability {
        .unavailable("言葉から作る機能は iPadOS 26 以降で使えます。")
    }

    func write(_ request: String, mode: ShaderMode) async throws -> ShaderDraft {
        throw AIDesignError.couldNotDesign
    }
}

enum ShaderWriters {
    static func make() -> any ShaderWriting {
        if #available(iOS 26.0, *) {
            OnDeviceShaderWriter()
        } else {
            UnsupportedShaderWriter()
        }
    }
}

/// 端末の中の言語モデル（Apple Intelligence）に書かせる。通信はしない
@available(iOS 26.0, *)
struct OnDeviceShaderWriter: ShaderWriting {
    func availability() -> AIAvailability {
        OnDeviceSceneDesigner().availability()
    }

    // 安全確認で止まりやすい言葉（「激しい」「暖かい」「炎」「爆発」など）は入れない
    static let instructions = """
    あなたは VJ（ライブの映像演出）のプログラマーです。
    利用者が書いた雰囲気に合う、動き続ける映像を、Metal Shading Language の関数の中身として書きます。

    書くのは次の関数の中身だけです（関数の宣言は書かない）:
    float3 shade(float2 p, float t, float beat, float pulse, float3 c1, float3 c2)
    - p: 画面の位置。中心が (0, 0)、縦は -1〜1、横は約 -1.78〜1.78、上がプラス
    - t: 時刻（秒）。動きは t で作る
    - beat: 拍の位置。pulse: 拍の頭で 1 になり、だんだん 0 に戻る値（拍に合わせて光らせたり弾ませたりする）
    - c1, c2: メインとサブの色。プログラムの中では c1 と c2 という名前で使う（ほかの名前の色の変数はない）
    - 最後に return float3(赤, 緑, 青) で、その点の色（0〜1）を返す。背景は黒（float3(0.0)）が基本
    - 必ず p を使い、画面の場所によって色や明るさが変わる絵にする（画面全体が同じ色になるものは使えない）
    - 動きは t に 0.3〜3.0 くらいを掛けて作る（大きくしすぎると、ちらつくだけになる）

    使える部品:
    float hash21(float2 p)   // 0〜1 の乱数
    float noise(float2 p)    // なめらかなノイズ 0〜1
    float fbm(float2 p)      // ノイズを重ねたもの 0〜1
    float2 rotate(float2 p, float a)   // 回転
    float sdCircle(float2 p, float r)  // 円までの距離
    float sdBox(float2 p, float2 b)    // 四角までの距離
    float fill(float d)              // 距離から塗り（内側 1）
    float glow(float d, float width) // 距離から光（線の近くほど明るい）
    float3 hsv(float h)              // 色相 h（0〜1）の鮮やかな色
    ほかに sin, cos, fract, floor, abs, length, mix, smoothstep, step, clamp, pow, exp, atan2 が使える。

    きまり:
    - while は使わない。for は「for (int i = 0; i < 8; i++)」のように回数を数字で書き、64 回まで
    - 小数は 1.0 のように書く。float3(1.0) は白
    - 20 行くらいまでの短いプログラムにする
    - 名前は日本語で 10 文字以内

    例 1「脈打つ輪」:
    \(ShaderSpec.samples[0].code)

    例 2「プラズマ」:
    \(ShaderSpec.samples[1].code)
    """

    func write(_ request: String, mode: ShaderMode) async throws -> ShaderDraft {
        do {
            let session = LanguageModelSession(instructions: mode == .solid ? Self.solidInstructions : Self.instructions)
            let response = try await session.respond(to: request, generating: ShaderIdea.self, includeSchemaInPrompt: true, options: GenerationOptions(temperature: 0.7))
            let idea = response.content
            return ShaderDraft(
                name: String(idea.name.prefix(20)),
                code: ShaderCodeCleaner.clean(idea.code, mode: mode),
                primary: GeneratorColor(rawValue: idea.firstColorChoice.rawValue) ?? .cyan,
                secondary: GeneratorColor(rawValue: idea.secondColorChoice.rawValue) ?? .pink
            )
        } catch {
            DiagnosticLog.write("AI がプログラムを書けなかった: \(error)")
            throw OnDeviceSceneDesigner.classify(error)
        }
    }

    // 安全確認で止まりやすい言葉は入れない
    static let solidInstructions = """
    あなたは VJ（ライブの映像演出）のプログラマーです。
    利用者が書いた雰囲気に合う、動き続ける立体の映像を、Metal Shading Language の関数の中身として書きます。

    書くのは次の関数の中身だけです（関数の宣言は書かない）:
    float map(float3 q, float t, float beat, float pulse)
    - q: 空間の位置。物は原点のまわり、半径 2 くらいの中に置く。カメラは原点の周りをゆっくり回りながら見ている
    - t: 時刻（秒）。動きは t で作る。pulse: 拍の頭で 1 になり、だんだん 0 に戻る値
    - 返すのは、q から物の表面までの距離（物の内側はマイナス）。陰影・霧・光のにじみ・色はアプリが付ける
    - 最後に return 距離; で返す

    使える部品:
    float sdSphere(float3 q, float r)          // 球までの距離
    float sdBox3(float3 q, float3 b)           // 箱までの距離（b は半分の大きさ）
    float sdTorus(float3 q, float R, float r)  // ドーナツ形（xz 平面に寝ている）
    float sdHexPrism(float3 q, float r, float h) // 六角柱（y が高さ）
    float smin(float a, float b, float k)      // 2 つの距離をなめらかにつなぐ
    float3 opRep(float3 q, float3 c)           // 空間を c ごとに繰り返す（0 の向きは繰り返さない）
    float3 rotY(float3 q, float a), float3 rotX(float3 q, float a)  // 回転
    float noise3(float3 q)                     // なめらかなノイズ 0〜1
    ほかに sin, cos, fract, floor, abs, length, min, max, mix, clamp, round が使える。

    きまり:
    - 2 つの形を合わせるときは min、なめらかに合わせるときは smin を使う
    - ノイズで表面をゆがめるときは 0.3 倍まで（大きくすると形が崩れる）
    - 返すのは距離（float 1 つ）だけ。色（float3）は返さない。色はアプリが付けるので、ブロックの色分けなどはできない。形と並び方で表す
    - while は使わない。for は「for (int i = 0; i < 8; i++)」のように回数を数字で書き、64 回まで
    - 小数は 1.0 のように書く。20 行くらいまでの短いプログラムにする
    - 名前は日本語で 10 文字以内

    例 1「\(ShaderSpec.solidSamples[0].name)」:
    \(ShaderSpec.solidSamples[0].code)

    例 2「\(ShaderSpec.solidSamples[1].name)」:
    \(ShaderSpec.solidSamples[1].code)
    """
}

@available(iOS 26.0, *)
@Generable
struct ShaderIdea {
    @Guide(description: "映像の短い名前（日本語、10 文字以内）")
    var name: String
    // プログラムの中に項目の名前（primary など）を書いてしまうことがあったので、プログラムに出てこない名前にする
    @Guide(description: "c1 として渡す色の名前")
    var firstColorChoice: IdeaColor
    @Guide(description: "c2 として渡す色の名前")
    var secondColorChoice: IdeaColor
    @Guide(description: "shade 関数の中身（Metal Shading Language）。最後は return float3(...);")
    var code: String
}

/// AI が書いたプログラムの余計な部分を取り除き、小さな言語モデルがくり返しやすい間違いを機械的に直す。
/// （エラーを見せて書き直させても、同じ間違いをくり返すことが実機で分かったため）
enum ShaderCodeCleaner {
    static func clean(_ code: String, mode: ShaderMode = .body) -> String {
        var text = code.trimmingCharacters(in: .whitespacesAndNewlines)
        // ```metal ... ``` の囲み
        if text.hasPrefix("```") {
            var lines = text.components(separatedBy: "\n")
            lines.removeFirst()
            if lines.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true { lines.removeLast() }
            text = lines.joined(separator: "\n")
        }
        // 「float3 shade(...) {」から書いてしまったときは、中身だけにする
        let declarationPattern = mode == .solid ? #"float\s+map\s*\([^)]*\)\s*\{"# : #"float3\s+shade\s*\([^)]*\)\s*\{"#
        if let declaration = text.range(of: declarationPattern, options: .regularExpression),
           let lastBrace = text.range(of: "}", options: .backwards), lastBrace.lowerBound > declaration.upperBound {
            text = String(text[declaration.upperBound..<lastBrace.lowerBound])
        }
        text = splitStatements(text)
        text = addMissingSemicolons(text)
        text = assignInsteadOfRedeclaring(text, mode: mode)
        text = renameShadowingVariables(text)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// shade に渡される値（p・t・beat・pulse・c1・c2）を「float beat = ...」のように宣言し直すと読み込めないので、
    /// 宣言を取って、渡された値に入れ直す形（beat = ...）にする
    static func assignInsteadOfRedeclaring(_ code: String, mode: ShaderMode = .body) -> String {
        let names = mode == .solid ? "q|t|beat|pulse" : "p|t|beat|pulse|c1|c2|bg|section"
        return code.replacingOccurrences(
            of: #"\b(?:float[234]?|half[234]?|int[234]?)\s+("# + names + #")\s*="#,
            with: "$1 =",
            options: .regularExpression
        )
    }

    /// 1 行に詰めて書いた文を、; ごとに改行する（エラーの行番号を意味のあるものにするため）。
    /// for (...;...;...) の中の ; では改行しない
    static func splitStatements(_ code: String) -> String {
        var result = ""
        var depth = 0
        var index = code.startIndex
        while index < code.endIndex {
            let character = code[index]
            result.append(character)
            switch character {
            case "(": depth += 1
            case ")": depth = max(depth - 1, 0)
            case ";" where depth == 0:
                // 後ろの空白を飛ばし、すでに改行があればそのまま
                var next = code.index(after: index)
                while next < code.endIndex, code[next] == " " || code[next] == "\t" { next = code.index(after: next) }
                if next < code.endIndex, code[next] != "\n" {
                    result.append("\n")
                    index = next
                    continue
                }
            default: break
            }
            index = code.index(after: index)
        }
        return result
    }

    /// ; を付け忘れた return の行と、最後の文に ; を補う
    static func addMissingSemicolons(_ code: String) -> String {
        var lines = code.components(separatedBy: "\n").map { line -> String in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("return"), !trimmed.hasSuffix(";"), !trimmed.hasSuffix("{") else { return line }
            return line.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression) + ";"
        }
        if let lastIndex = lines.lastIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            let trimmed = lines[lastIndex].trimmingCharacters(in: .whitespaces)
            if !trimmed.hasSuffix(";"), !trimmed.hasSuffix("}") { lines[lastIndex] += ";" }
        }
        return lines.joined(separator: "\n")
    }

    /// 関数と同じ名前の変数（float glow = ...; のあとに glow(...) を呼ぶ、など）があれば、
    /// 変数のほうを「名前_v」に付け替える。関数の呼び出し（名前の直後が「(」）はそのまま残す
    static func renameShadowingVariables(_ code: String) -> String {
        let declaration = try? NSRegularExpression(pattern: #"\b(?:float[234]?|half[234]?|int[234]?|bool)\s+([A-Za-z_][A-Za-z0-9_]*)\s*(?:=|;)"#)
        let range = NSRange(code.startIndex..., in: code)
        let names = Set((declaration?.matches(in: code, range: range) ?? []).compactMap { match in
            Range(match.range(at: 1), in: code).map { String(code[$0]) }
        })
        var text = code
        for name in names.sorted() {
            // その名前を関数として呼んでいなければ、付け替えなくてよい
            guard text.range(of: #"\b\#(name)\s*\("#, options: .regularExpression) != nil else { continue }
            guard let variable = try? NSRegularExpression(pattern: #"\b\#(name)\b(?!\s*\()"#) else { continue }
            text = variable.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "\(name)_v")
        }
        return text
    }
}

/// よくある読み込みのエラーに、AI が直し方を分かるよう日本語のヒントを付ける
enum ShaderErrorHints {
    /// 部品の正しい書き方（引数の数や型を間違えたときに見せる）
    static let usages: [String: String] = [
        "hash21": "float hash21(float2 p)",
        "hash31": "float hash31(float3 p)",
        "noise": "float noise(float2 p)",
        "noise3": "float noise3(float3 q)",
        "fbm": "float fbm(float2 p)",
        "rotate": "float2 rotate(float2 p, float a)",
        "rotY": "float3 rotY(float3 q, float a)",
        "rotX": "float3 rotX(float3 q, float a)",
        "sdCircle": "float sdCircle(float2 p, float r)",
        "sdBox": "float sdBox(float2 p, float2 b)",
        "sdSphere": "float sdSphere(float3 q, float r)",
        "sdBox3": "float sdBox3(float3 q, float3 b)",
        "sdTorus": "float sdTorus(float3 q, float R, float r)",
        "sdHexPrism": "float sdHexPrism(float3 q, float r, float h)",
        "smin": "float smin(float a, float b, float k)（k は省いてもよい）",
        "opRep": "float3 opRep(float3 q, float3 c)",
        "fill": "float fill(float d)",
        "glow": "float glow(float d, float width)",
        "hsv": "float3 hsv(float h)",
    ]

    static func hints(for problem: String, mode: ShaderMode) -> [String] {
        var hints: [String] = []
        func add(_ hint: String) { if !hints.contains(hint) { hints.append(hint) } }

        if problem.contains("return object of type 'float' with an rvalue of type 'float3'") {
            add(mode == .solid
                ? "map は表面までの距離（float 1 つ）を返します。色（float3）は返さないでください。色はアプリが付けます"
                : "返す値の型が違います。shade は色を return float3(...) で返します")
        }
        if problem.contains("return object of type 'float3' with an rvalue of type 'float'") {
            add("shade は色（float3）を返します。明るさ v だけなら return float3(v); や return c1 * v; のように float3 にしてください")
        }
        for name in captures(in: problem, pattern: #"no matching function for call to '([A-Za-z_][A-Za-z0-9_]*)'"#) {
            if let usage = usages[name] {
                add("\(name) の引数の数や型が違います。正しい書き方: \(usage)")
            } else {
                add("\(name) の引数の数や型が違います（float・float2・float3 の違いに気をつけてください）")
            }
        }
        for name in captures(in: problem, pattern: #"use of undeclared identifier '([A-Za-z_][A-Za-z0-9_]*)'"#) {
            add("\(name) という名前はありません。使えるのは、説明にある部品と変数（\(mode == .solid ? "q, t, beat, pulse" : "p, t, beat, pulse, c1, c2")）と、自分で宣言した変数だけです")
        }
        if problem.contains("redefinition of") {
            add("同じ名前の変数を 2 回宣言しています。2 回目は宣言を付けずに入れ直す（a = ...;）か、別の名前にしてください")
        }
        return hints
    }

    private static func captures(in text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range(at: 1), in: text).map { String(text[$0]) }
        }
    }
}
