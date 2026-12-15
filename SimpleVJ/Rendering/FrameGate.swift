import os

/// GPU で処理中のフレーム数を数え、上限に達していたら次のフレームを飛ばすための門番。
/// 描画が間に合わないときに待たずに飛ばすことで、処理が溜まってメモリが増え続けるのを防ぐ。
final class FrameGate: Sendable {
    private struct Counts {
        var inFlight = 0
        var dropped = 0
    }

    let maxInFlight: Int
    private let counts = OSAllocatedUnfairLock(initialState: Counts())

    init(maxInFlight: Int = 1) {
        self.maxInFlight = max(maxInFlight, 1)
    }

    /// フレームを始めてよければ true を返す。false のときはそのフレームを飛ばす。
    func tryEnter() -> Bool {
        counts.withLock { c in
            if c.inFlight >= maxInFlight {
                c.dropped += 1
                return false
            }
            c.inFlight += 1
            return true
        }
    }

    /// GPU の処理が終わったフレームを返す。
    func leave() {
        counts.withLock { c in
            c.inFlight = max(c.inFlight - 1, 0)
        }
    }

    var inFlight: Int { counts.withLock { $0.inFlight } }
    /// これまでに飛ばしたフレーム数
    var droppedFrames: Int { counts.withLock { $0.dropped } }
}
