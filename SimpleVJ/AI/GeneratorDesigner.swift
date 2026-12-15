import Foundation
import FoundationModels

/// 言葉（雰囲気の説明）から、ジェネレーターの設定を作る
protocol GeneratorDesigning: Sendable {
    /// 使えるかどうか。使えないときは画面に出す理由
    func availability() -> AIAvailability
    func design(_ prompt: String) async throws -> GeneratorSpec
}

/// AI が使えるか
enum AIAvailability: Equatable, Sendable {
    case available
    case unavailable(String)
}

enum GeneratorDesignError: LocalizedError, Equatable {
    /// 言語モデルが断った・作れなかった
    case couldNotDesign
    /// 日本語などに対応していない
    case unsupportedLanguage
    /// Apple の安全確認で止められた（「激しい」「暖かい」など、ふつうの言葉でも止まることがある）
    case blockedBySafety

    var errorDescription: String? {
        switch self {
        case .couldNotDesign: "うまく作れませんでした。言い方を変えて試してください。"
        case .unsupportedLanguage: "この言語には対応していません。端末の言語の設定を確かめてください。"
        case .blockedBySafety: "Apple の安全確認で止められました。「激しい」「暖かい」など一部の言葉で止まることがあります。別の言い方に変えて試してください（例:「激しい」→「盛り上がる」、「暖かい」→「夕暮れ」）。"
        }
    }
}

/// iPadOS 26 より前の iPad で使う。言語モデルがないので、使えないことだけを伝える
struct UnsupportedGeneratorDesigner: GeneratorDesigning {
    func availability() -> AIAvailability {
        .unavailable("言葉から作る機能は iPadOS 26 以降で使えます。")
    }

    func design(_ prompt: String) async throws -> GeneratorSpec {
        throw GeneratorDesignError.couldNotDesign
    }
}

enum GeneratorDesigners {
    /// この iPad で使う作り手
    static func make() -> any GeneratorDesigning {
        if #available(iOS 26.0, *) {
            OnDeviceGeneratorDesigner()
        } else {
            UnsupportedGeneratorDesigner()
        }
    }
}

/// 端末の中の言語モデル（Apple Intelligence）で作る。通信はしない
@available(iOS 26.0, *)
struct OnDeviceGeneratorDesigner: GeneratorDesigning {
    func availability() -> AIAvailability {
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            return model.supportsLocale() ? .available : .unavailable(GeneratorDesignError.unsupportedLanguage.errorDescription ?? "")
        case .unavailable(let reason):
            return .unavailable(Self.message(for: reason))
        }
    }

    /// 使えない理由を、利用者がすることの分かる文にする
    static func message(for reason: SystemLanguageModel.Availability.UnavailableReason) -> String {
        switch reason {
        case .deviceNotEligible:
            "この iPad は Apple Intelligence に対応していません。"
        case .appleIntelligenceNotEnabled:
            "設定アプリの「Apple Intelligence と Siri」で Apple Intelligence をオンにしてください。"
        case .modelNotReady:
            "Apple Intelligence のモデルを準備中です。しばらく待ってから試してください。"
        @unknown default:
            "Apple Intelligence が使えません。"
        }
    }

    static let instructions = """
    あなたは VJ（ライブの映像演出）のアシスタントです。
    利用者が書いた雰囲気に合う、繰り返し動く映像の図柄・色・速さを選んでください。
    図柄は雰囲気でいちばん合うものを選び、gradient ばかりにしないでください。

    図柄の選び方:
    - 宇宙・星・ワープ・飛ぶ → starfield
    - ネオン・レーザー・クラブ・ライブ → laser
    - テクノ・フラッシュ・点滅・盛り上がり → strobe
    - 渦・サイケ・トンネル・円 → tunnel
    - レトロ・ゲーム・ポップ → checker
    - 疾走・スピード・縞 → stripes
    - ノイズ・グリッチ・砂嵐・古いテレビ → noise
    - 夕焼け・空・海・やさしい → gradient

    色の選び方:
    - 白黒・モノクロ → primary は white、secondary は black
    - 夜・ネオン → pink と cyan
    - 夕焼け・夕暮れ・オレンジ → red と yellow
    - 海・冷たい・氷 → cyan と white
    - カラフル・虹 → rainbow
    メインの色とサブの色は違う色にしてください。

    速さ: ゆっくり・漂う・落ち着いた → 0.1〜0.3、ふつう → 0.5、速い・盛り上がる → 0.8〜1.0
    拍に合わせる: 踊る・盛り上がる・クラブ → true、漂う・静か → false

    例:
    - 「宇宙をゆっくり漂う」→ starfield、white と cyan、速さ 0.2、拍に合わせない
    - 「テクノ、白黒」→ strobe、white と black、速さ 0.9、拍に合わせる
    - 「夜の街、ネオン、速め」→ laser、pink と cyan、速さ 0.8、拍に合わせる
    """

    func design(_ prompt: String) async throws -> GeneratorSpec {
        // 安全確認は、おだやかな言葉でもたまに止まる（同じ言葉でも毎回ではない）ので、止まったら 1 回だけやり直す
        var lastError = GeneratorDesignError.couldNotDesign
        for _ in 0..<2 {
            do {
                let session = LanguageModelSession(instructions: Self.instructions)
                let response = try await session.respond(to: prompt, generating: GeneratorIdea.self, includeSchemaInPrompt: true)
                return response.content.spec
            } catch {
                // 画面には分かりやすい文だけを出し、原因は診断ログに残す
                DiagnosticLog.write("言葉で動画を作れなかった: \(error)")
                lastError = Self.classify(error)
                guard lastError == .blockedBySafety else { throw lastError }
            }
        }
        throw lastError
    }

    /// 言語モデルのエラーを、画面に出す種類に分ける（iOS 27 から新しいエラーの型が増えた）
    static func classify(_ error: any Error) -> GeneratorDesignError {
        if #available(iOS 27.0, *), let error = error as? LanguageModelError {
            switch error {
            case .guardrailViolation, .refusal: return .blockedBySafety
            case .unsupportedLanguageOrLocale: return .unsupportedLanguage
            default: return .couldNotDesign
            }
        }
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .guardrailViolation, .refusal: return .blockedBySafety
            case .unsupportedLanguageOrLocale: return .unsupportedLanguage
            default: return .couldNotDesign
            }
        }
        return .couldNotDesign
    }
}

// MARK: - 言語モデルに答えさせる形

/// 言語モデルが選ぶ図柄（GeneratorPattern と同じ名前にそろえる）
@available(iOS 26.0, *)
@Generable
enum IdeaPattern: String, CaseIterable {
    case gradient, tunnel, stripes, checker, starfield, noise, laser, strobe
}

/// 言語モデルが選ぶ色（GeneratorColor と同じ名前にそろえる）
@available(iOS 26.0, *)
@Generable
enum IdeaColor: String, CaseIterable {
    case white, black, red, yellow, cyan, pink, rainbow
}

@available(iOS 26.0, *)
@Generable
struct GeneratorIdea {
    @Guide(description: "図柄。gradient=2色のグラデーションが流れる、tunnel=同心円が広がる、stripes=斜めの縞が流れる、checker=市松模様が回る、starfield=星が飛んでくる、noise=テレビの砂嵐、laser=光の線が扇形に揺れる、strobe=拍に合わせて光る")
    var pattern: IdeaPattern
    @Guide(description: "メインの色。rainbow は色が順に変わり続ける")
    var primary: IdeaColor
    @Guide(description: "サブの色。メインと違う色")
    var secondary: IdeaColor
    @Guide(description: "動きの速さ。0 がいちばん遅く、1 がいちばん速い", .range(0...1))
    var speed: Double
    @Guide(description: "拍（BPM）に合わせて動きを強めるか")
    var beatSync: Bool
}

@available(iOS 26.0, *)
extension GeneratorIdea {
    /// アプリの設定に直す。名前がそろっているので変換は失敗しないが、念のため既定の値で補う
    var spec: GeneratorSpec {
        GeneratorDesignMapping.spec(
            pattern: pattern.rawValue,
            primary: primary.rawValue,
            secondary: secondary.rawValue,
            speed: speed,
            beatSync: beatSync
        )
    }
}

/// 言語モデルの答え（名前と値）を、アプリの設定に直す
enum GeneratorDesignMapping {
    static func spec(pattern: String, primary: String, secondary: String, speed: Double, beatSync: Bool) -> GeneratorSpec {
        let resolvedPattern = GeneratorPattern(rawValue: pattern) ?? .gradient
        var spec = resolvedPattern.defaultSpec
        spec.primary = GeneratorColor(rawValue: primary) ?? spec.primary
        spec.secondary = GeneratorColor(rawValue: secondary) ?? spec.secondary
        // 同じ色だと図柄が見えなくなるので、サブを黒か白にする
        if spec.primary == spec.secondary {
            spec.secondary = spec.primary == .black ? .white : .black
        }
        spec.speed = speed.isFinite ? speed : 0.5
        spec.beatSync = beatSync
        return spec
    }
}
