import Foundation
import FoundationModels

/// 言葉（雰囲気の説明）から、シーン（図形と動きの組み合わせ）を作る
protocol SceneDesigning: Sendable {
    /// 使えるかどうか。使えないときは画面に出す理由
    func availability() -> AIAvailability
    func design(_ prompt: String) async throws -> SceneSpec
}

/// AI が使えるか
enum AIAvailability: Equatable, Sendable {
    case available
    case unavailable(String)
}

enum AIDesignError: LocalizedError, Equatable {
    /// 言語モデルが作れなかった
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
struct UnsupportedSceneDesigner: SceneDesigning {
    func availability() -> AIAvailability {
        .unavailable("言葉から作る機能は iPadOS 26 以降で使えます。")
    }

    func design(_ prompt: String) async throws -> SceneSpec {
        throw AIDesignError.couldNotDesign
    }
}

enum SceneDesigners {
    /// この iPad で使う作り手
    static func make() -> any SceneDesigning {
        if #available(iOS 26.0, *) {
            OnDeviceSceneDesigner()
        } else {
            UnsupportedSceneDesigner()
        }
    }
}

/// 端末の中の言語モデル（Apple Intelligence）で作る。通信はしない
@available(iOS 26.0, *)
struct OnDeviceSceneDesigner: SceneDesigning {
    func availability() -> AIAvailability {
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            return model.supportsLocale() ? .available : .unavailable(AIDesignError.unsupportedLanguage.errorDescription ?? "")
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

    // 安全確認で止まりやすい言葉（「激しい」「暖かい」「炎」「催眠」「警告」「壊れた」など）は入れない
    static let instructions = """
    あなたは VJ（ライブの映像演出）のアシスタントです。
    利用者が書いた雰囲気に合う、動き続ける映像を、背景と図形の層の組み合わせで考えてください。
    層は 2〜3 枚がちょうどよい。主役の層を 1 枚決め、ほかの層は小さく脇役にします。
    映像なので、どの層にも必ず動き（motion）を付けます。止まった層（still）は多くても 1 枚です。

    考え方:
    - 背景は暗い色にすると図形が映える。映像の上に重ねたいときは背景 none
    - 光るような見た目には glow を true にする
    - ゆっくり・漂う・静か → speed は slow、beat は none
    - 踊る・盛り上がる・クラブ・テクノ → speed は fast、beat は bounce か flash
    - 宇宙・星 → dot や star を scatter に置き、flowLeft で流す
    - ネオン・夜 → ring や line を pink と cyan で、glow、spin
    - レトロ・ゲーム → square を grid に、flash
    - 桜・雪・雨 → circle や dot を scatter に置き、flowDown

    例:
    - 「宇宙をゆっくり漂う」→ 背景 solid black。層1: dot、scatter、30 個、small、white、glow、flowLeft、slow。層2: star、scatter、6 個、small、cyan、spin、slow
    - 「夜のクラブ、ネオン」→ 背景 gradient black と black。層1: ring、center、5 個、large、pink、glow、breathe、fast、bounce。層2: line、center、12 個、large、cyan、glow、spin、medium、flash
    """

    func design(_ prompt: String) async throws -> SceneSpec {
        // 安全確認は、おだやかな言葉でもたまに止まる（同じ言葉でも毎回ではない）ので、止まったら 1 回だけやり直す
        var lastError = AIDesignError.couldNotDesign
        for _ in 0..<2 {
            do {
                let session = LanguageModelSession(instructions: Self.instructions)
                // 作り直すたびに違う案が出るよう、揺らぎを大きめにする
                let options = GenerationOptions(temperature: 0.9)
                let response = try await session.respond(to: prompt, generating: SceneIdea.self, includeSchemaInPrompt: true, options: options)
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
    static func classify(_ error: any Error) -> AIDesignError {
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

// MARK: - 言語モデルに答えさせる形（名前はアプリの設定とそろえる）

@available(iOS 26.0, *)
@Generable
enum IdeaColor: String, CaseIterable {
    case white, black, red, yellow, cyan, pink, rainbow
}

@available(iOS 26.0, *)
@Generable
enum IdeaShape: String, CaseIterable {
    case circle, ring, line, triangle, square, hexagon, star, dot
}

@available(iOS 26.0, *)
@Generable
enum IdeaArrangement: String, CaseIterable {
    case center, ring, grid, scatter, row
}

@available(iOS 26.0, *)
@Generable
enum IdeaFlow: String, CaseIterable {
    case none, up, down, left, right
}

@available(iOS 26.0, *)
@Generable
enum IdeaBackground: String, CaseIterable {
    case solid, gradient, none
}

@available(iOS 26.0, *)
@Generable
enum IdeaMotion: String, CaseIterable {
    case spin, spinReverse, flowUp, flowDown, flowLeft, flowRight, breathe, still
}

@available(iOS 26.0, *)
@Generable
enum IdeaSpeed: String, CaseIterable {
    case slow, medium, fast
}

@available(iOS 26.0, *)
@Generable
enum IdeaSize: String, CaseIterable {
    case small, medium, large
}

@available(iOS 26.0, *)
@Generable
enum IdeaBeat: String, CaseIterable {
    case none, bounce, flash
}

/// 層の答えの形。数や真偽の項目は言語モデルが既定の値のまま残しがちなので、動きは選択肢で選ばせる。
/// 動きを先に答えさせるため、図形のすぐ後に置く
@available(iOS 26.0, *)
@Generable
struct LayerIdea {
    @Guide(description: "図形。circle=円、ring=輪、line=線、triangle=三角、square=四角、hexagon=六角形、star=星、dot=光の粒")
    var shape: IdeaShape
    @Guide(description: "動き。spin=回る、spinReverse=逆に回る、flowUp/flowDown/flowLeft/flowRight=その向きに流れる、breathe=伸び縮み、still=止まる")
    var motion: IdeaMotion
    @Guide(description: "動きの速さ")
    var speed: IdeaSpeed
    @Guide(description: "拍に合わせた動き。bounce=拍で弾む、flash=拍で光る、none=合わせない")
    var beat: IdeaBeat
    @Guide(description: "並べ方。center=中央に重ねて放射状、ring=中心を囲む輪、grid=格子、scatter=ばらまく、row=横一列")
    var arrangement: IdeaArrangement
    @Guide(description: "図形の数", .range(1...30))
    var count: Int
    @Guide(description: "図形の大きさ")
    var size: IdeaSize
    @Guide(description: "色。rainbow は色が順に変わる")
    var color: IdeaColor
    @Guide(description: "光を足すように重ねるか")
    var glow: Bool
}

@available(iOS 26.0, *)
@Generable
struct SceneIdea {
    @Guide(description: "映像の短い名前（日本語、10 文字以内）")
    var name: String
    @Guide(description: "背景。solid=単色、gradient=上から下への 2 色、none=透明")
    var background: IdeaBackground
    @Guide(description: "背景の色（gradient では上の色）")
    var backgroundColor: IdeaColor
    @Guide(description: "gradient の下の色")
    var backgroundColor2: IdeaColor
    @Guide(description: "図形の層。2〜3 枚がちょうどよい（多くても 4 枚）", .count(1...4))
    var layers: [LayerIdea]
}

@available(iOS 26.0, *)
extension SceneIdea {
    /// アプリの設定に直す
    var spec: SceneSpec {
        SceneDesignMapping.spec(
            name: name,
            background: background.rawValue,
            backgroundColor: backgroundColor.rawValue,
            backgroundColor2: backgroundColor2.rawValue,
            layers: layers.map { layer in
                SceneDesignMapping.LayerValues(
                    shape: layer.shape.rawValue, motion: layer.motion.rawValue, speed: layer.speed.rawValue,
                    beat: layer.beat.rawValue, arrangement: layer.arrangement.rawValue, count: layer.count,
                    size: layer.size.rawValue, color: layer.color.rawValue, glow: layer.glow
                )
            }
        )
    }
}

/// 言語モデルの答え（選択肢の名前）を、アプリの設定に直す。知らない名前は既定の値で補い、範囲の外は収める
enum SceneDesignMapping {
    struct LayerValues {
        var shape: String
        var motion: String
        var speed: String
        var beat: String
        var arrangement: String
        var count: Int
        var size: String
        var color: String
        var glow: Bool
    }

    static func spec(name: String, background: String, backgroundColor: String, backgroundColor2: String, layers: [LayerValues]) -> SceneSpec {
        var spec = SceneSpec(
            name: name,
            background: SceneBackground(rawValue: background) ?? .solid,
            backgroundColor: GeneratorColor(rawValue: backgroundColor) ?? .black,
            backgroundColor2: GeneratorColor(rawValue: backgroundColor2) ?? .black,
            layers: layers.map(layer)
        ).normalized()
        // 映像なので、全部の層が止まっていたら最初の層をゆっくり回して伸び縮みさせる
        if spec.layers.allSatisfy(isStill) {
            spec.layers[0].rotation = 0.2
            spec.layers[0].breathe = 0.3
        }
        return spec
    }

    static func isStill(_ layer: SceneLayer) -> Bool {
        layer.rotation == 0 && (layer.flow == .none || layer.flowSpeed == 0) && layer.breathe == 0 && !layer.beatBounce && !layer.beatFlash
    }

    private static func layer(_ values: LayerValues) -> SceneLayer {
        let speed: Double = switch values.speed {
        case "slow": 0.2
        case "fast": 0.9
        default: 0.5
        }
        let size: Double = switch values.size {
        case "small": 0.15
        case "large": 0.75
        default: 0.4
        }
        var layer = SceneLayer(
            shape: SceneShape(rawValue: values.shape) ?? .circle,
            arrangement: SceneArrangement(rawValue: values.arrangement) ?? .center,
            count: values.count,
            size: size,
            color: GeneratorColor(rawValue: values.color) ?? .white,
            opacity: 0.9,
            additive: values.glow,
            rotation: 0,
            flow: .none,
            flowSpeed: 0,
            breathe: 0,
            beatBounce: values.beat == "bounce",
            beatFlash: values.beat == "flash"
        )
        switch values.motion {
        case "spin": layer.rotation = speed
        case "spinReverse": layer.rotation = -speed
        case "flowUp": (layer.flow, layer.flowSpeed) = (.up, speed)
        case "flowDown": (layer.flow, layer.flowSpeed) = (.down, speed)
        case "flowLeft": (layer.flow, layer.flowSpeed) = (.left, speed)
        case "flowRight": (layer.flow, layer.flowSpeed) = (.right, speed)
        case "breathe": layer.breathe = 0.3 + 0.7 * speed
        default: break
        }
        return layer
    }
}
