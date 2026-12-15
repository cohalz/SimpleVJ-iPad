import Foundation

/// BPM と「1 拍目の時刻」から、ある時刻が何拍目かを求める時計。
/// 時刻は CACurrentMediaTime（秒）を使う。レンダースレッドからも使うので値型にしている。
struct BeatClock: Equatable, Sendable {
    static let bpmRange: ClosedRange<Double> = 40...240
    static let beatsPerBar = 4

    private(set) var bpm: Double
    /// 拍の位置が 0（1 拍目の頭）になる時刻
    private(set) var origin: TimeInterval

    init(bpm: Double = 120, origin: TimeInterval = 0) {
        self.bpm = Self.clamp(bpm)
        self.origin = origin
    }

    /// `time` の拍の位置（1 拍目の頭からの拍数。小数を含む）
    func beatPosition(at time: TimeInterval) -> Double {
        (time - origin) * bpm / 60
    }

    /// `time` が小節の何拍目か（1〜4）
    func beatInBar(at time: TimeInterval) -> Int {
        let beat = Int(beatPosition(at: time).rounded(.down))
        let index = ((beat % Self.beatsPerBar) + Self.beatsPerBar) % Self.beatsPerBar
        return index + 1
    }

    /// BPM を変える。`time` の拍の位置は変えない（テンポを変えても拍が飛ばないように）。
    mutating func setBPM(_ newValue: Double, at time: TimeInterval) {
        let position = beatPosition(at: time)
        bpm = Self.clamp(newValue)
        origin = time - position * 60 / bpm
    }

    /// `time` を 1 拍目の頭にする（Restart）
    mutating func restart(at time: TimeInterval) {
        origin = time
    }

    static func clamp(_ bpm: Double) -> Double {
        guard bpm.isFinite else { return 120 }
        return min(max(bpm, bpmRange.lowerBound), bpmRange.upperBound)
    }
}

/// タップテンポ。叩いた間隔の平均から BPM を出す。
struct TapTempo: Sendable {
    /// 平均に使う間隔の数（直近 8 回まで）
    static let maxIntervals = 8
    /// この秒数より間があいたら、次のタップから数え直す
    static let resetInterval: TimeInterval = 2

    private var taps: [TimeInterval] = []

    /// 叩いた時刻を渡す。2 回目以降は BPM を返し、1 回目（数え直しを含む）は nil を返す。
    mutating func tap(at time: TimeInterval) -> Double? {
        if let last = taps.last, time - last > Self.resetInterval || time <= last {
            taps.removeAll()
        }
        taps.append(time)
        if taps.count > Self.maxIntervals + 1 {
            taps.removeFirst(taps.count - (Self.maxIntervals + 1))
        }
        guard taps.count >= 2, let first = taps.first, let last = taps.last else { return nil }
        let averageInterval = (last - first) / Double(taps.count - 1)
        return BeatClock.clamp(60 / averageInterval)
    }
}
