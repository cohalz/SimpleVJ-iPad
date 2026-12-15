import Foundation

/// A/B の自動切り替えの方法
enum AutoSwitchMode: String, CaseIterable, Identifiable, Sendable {
    /// 自動では切り替えない
    case stop
    /// 区切りの頭で一瞬で切り替える
    case cut
    /// 区切りの間ずっとフェードする
    case mix
    /// 区切りの前半は止め、後半でフェードする
    case half

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .stop: "Stop"
        case .cut: "Cut"
        case .mix: "Mix"
        case .half: "Half"
        }
    }
}

/// 自動切り替えの計画。レンダースレッドが毎フレーム、その時刻のクロスフェーダーの値を求める。
struct AutoSwitchPlan: Equatable, Sendable {
    static let beatsPerSwitchChoices = [1, 2, 4, 8, 16]

    var clock: BeatClock
    var mode: AutoSwitchMode
    /// 何拍ごとに A/B を入れ替えるか（SwitchDuration）
    var beatsPerSwitch: Int
    /// 区切りの頭で A と B のどちらにいるかの組み合わせ。
    /// 0 なら偶数番目の区切りの頭が A（0）、1 なら B（1）。始めたときの位置に合わせるために使う。
    var parity: Int = 0

    /// `time` のクロスフェーダーの値（0 = A、1 = B）。Stop のときは nil。
    func crossfade(at time: TimeInterval) -> Double? {
        Self.crossfade(mode: mode, beatPosition: clock.beatPosition(at: time), beatsPerSwitch: beatsPerSwitch, parity: parity)
    }

    /// 区切りの番号と、区切りの中の進み具合（0〜1）から値を求める
    static func crossfade(mode: AutoSwitchMode, beatPosition: Double, beatsPerSwitch: Int, parity: Int) -> Double? {
        guard mode != .stop, beatPosition.isFinite else { return nil }
        let length = Double(max(beatsPerSwitch, 1))
        let segment = (beatPosition / length).rounded(.down)
        let progress = beatPosition / length - segment
        // この区切りの頭にいる側と、向かう側
        let startsAtB = (Int(segment) + parity) % 2 != 0
        let from: Double = startsAtB ? 1 : 0
        let to = 1 - from

        let amount: Double = switch mode {
        case .stop: 0
        case .cut: 0
        case .mix: progress
        case .half: progress < 0.5 ? 0 : (progress - 0.5) * 2
        }
        return from + (to - from) * amount
    }

    /// `time` の区切りの頭で、`crossfade` に近い側にいるような parity を返す。
    /// （自動切り替えを始めたときに、いまの映像から急に飛ばないようにする）
    static func parity(matching crossfade: Double, clock: BeatClock, beatsPerSwitch: Int, at time: TimeInterval) -> Int {
        let length = Double(max(beatsPerSwitch, 1))
        let segment = Int((clock.beatPosition(at: time) / length).rounded(.down))
        let wantB = crossfade >= 0.5
        let segmentIsOdd = ((segment % 2) + 2) % 2 == 1
        return (wantB != segmentIsOdd) ? 1 : 0
    }
}
