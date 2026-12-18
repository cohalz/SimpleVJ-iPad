import Foundation

/// エフェクトの段を拍で動かす設定。パラメーターを 1 つ選んで拍に合わせて上げ下げするか、エフェクトのオン / オフを切り替える
struct BeatModulation: Codable, Equatable, Hashable, Sendable {
    /// 動かすもの
    enum Target: String, Codable, CaseIterable, Identifiable, Sendable {
        case x, y, z
        /// エフェクトをかける・かけないを切り替える
        case onOff

        var id: String { rawValue }
    }

    /// 動き方（「長さ」1 回分の中での動き）
    enum Shape: String, Codable, CaseIterable, Identifiable, Sendable {
        /// 頭でいちばん強く、すぐに弱まる
        case pulse
        /// なめらかに上がって下がる
        case triangle
        /// 1 回ごとに強い・弱いが入れ替わる
        case toggle
        /// 4 段階で上がり、5 回目に最初の段へ戻る
        case steps
        /// 1 回ごとに違う値（同じ拍なら同じ値）
        case random

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .pulse: "跳ねて戻る"
            case .triangle: "往復"
            case .toggle: "切り替え"
            case .steps: "一段ずつ"
            case .random: "ばらばら"
            }
        }
    }

    /// 選べる長さ（拍）
    static let lengthChoices: [Double] = [0.25, 0.5, 1, 2, 4]

    var target: Target
    var shape: Shape = .pulse
    /// 1 回分の長さ（拍）
    var beats: Double = 1 {
        didSet { beats = Self.clampLength(beats) }
    }
    /// どれだけ動かすか（0〜1）
    var depth: Double = 0.5 {
        didSet { depth = Self.clampDepth(depth) }
    }

    init(target: Target, shape: Shape = .pulse, beats: Double = 1, depth: Double = 0.5) {
        self.target = target
        self.shape = shape
        self.beats = Self.clampLength(beats)
        self.depth = Self.clampDepth(depth)
    }

    static func clampLength(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return 1 }
        // 選べる長さのうち、いちばん近いものにそろえる
        return lengthChoices.min { abs($0 - value) < abs($1 - value) } ?? 1
    }

    static func clampDepth(_ value: Double) -> Double {
        guard value.isFinite else { return 0.5 }
        return min(max(value, 0), 1)
    }

    /// 拍の位置 `beat` での動きの強さ（0〜1）
    func wave(beat: Double) -> Double {
        let position = beat / beats
        let index = position.rounded(.down)
        let phase = position - index
        switch shape {
        case .pulse:
            return exp(-6 * phase)
        case .triangle:
            return 0.5 - 0.5 * cos(2 * .pi * phase)
        case .toggle:
            return Int(index).isMultiple(of: 2) ? 1 : 0
        case .steps:
            return Double((Int(index) % 4 + 4) % 4) / 3
        case .random:
            let hashed = sin(index * 12.9898 + 78.233) * 43758.5453
            return hashed - hashed.rounded(.down)
        }
    }

    /// パラメーターを動かす。スライダーの値から、深さの分だけ上げる（1 で止める）。オン / オフを動かすときはそのまま
    func modulated(_ parameters: EffectParameters, beat: Double) -> EffectParameters {
        let amount = depth * wave(beat: beat)
        var result = parameters
        switch target {
        case .x: result.x = min(parameters.x + amount, 1)
        case .y: result.y = min(parameters.y + amount, 1)
        case .z: result.z = min(parameters.z + amount, 1)
        case .onOff: break
        }
        return result
    }

    /// オン / オフを動かすとき、いまエフェクトをかけるか（動きが半分より強い間だけかける）。
    /// パラメーターを動かすときは常にかける
    func isApplied(beat: Double) -> Bool {
        target != .onOff || wave(beat: beat) > 0.5
    }

    /// エフェクトを追加して「拍で動かす」をオンにしたときの設定
    static func initial(for kind: EffectKind) -> BeatModulation {
        let shape: Shape = (kind == .kaleidoscope || kind == .triangleKaleidoscope) ? .steps : .pulse
        // オン / オフは、跳ねて戻るだと一瞬しかかからないので、切り替えにする
        let target = kind.defaultBeatTarget
        return BeatModulation(target: target, shape: target == .onOff ? .toggle : shape)
    }
}

extension EffectKind {
    /// もともと拍で動くエフェクト（「拍で動かす」の設定を出さない）
    var isBeatDriven: Bool {
        switch self {
        case .bpmBump, .bpmStrobe, .bpmFlash, .bpmZoom: true
        default: false
        }
    }

    /// 「拍で動かす」で選べる、動かすもの（パラメーターの数だけと、オン / オフ）
    var beatTargets: [BeatModulation.Target] {
        let parameters: [BeatModulation.Target] = [.x, .y, .z]
        return Array(parameters.prefix(parameterNames.count)) + [.onOff]
    }

    /// 動かすものの名前
    func beatTargetName(_ target: BeatModulation.Target) -> String {
        switch target {
        case .x: parameterNames.first ?? "X"
        case .y: parameterNames.dropFirst().first ?? "Y"
        case .z: parameterNames.dropFirst(2).first ?? "Z"
        case .onOff: "オン / オフ"
        }
    }

    /// 「拍で動かす」をオンにしたときに最初から選んでおく、見た目がいちばん変わるもの
    var defaultBeatTarget: BeatModulation.Target {
        switch self {
        case .colorControls, .hueRotate, .blur, .pixellate, .logoBounce, .posterize, .vignette,
             .motionBlur, .crystallize, .halftone, .edges, .rgbSplit:
            .x
        case .monochrome, .twoTone, .bloom:
            .y
        case .zoomBlur, .kaleidoscope, .twirl, .bulge, .triangleKaleidoscope, .blockNoise:
            .z
        case .invert, .mirror, .thermal, .xRay, .comic,
             .bpmBump, .bpmStrobe, .bpmFlash, .bpmZoom:
            .onOff
        }
    }
}
