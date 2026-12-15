import CoreGraphics
import QuartzCore
import os

/// マスター映像を表示する先（iPad のプレビュー、Step 7 で外部ディスプレイ）。
/// 大きさと表示状態は UI スレッドが書き、レンダースレッドが読むのでロックで守る。
final class OutputTarget: @unchecked Sendable {
    private struct Shared {
        var drawableSize: CGSize = .zero
        var isVisible = false
        var scaleMode: ScaleMode = .fit
    }

    /// nextDrawable はスレッドセーフなので、レンダースレッドから直接呼んでよい
    let layer: CAMetalLayer
    private let shared = OSAllocatedUnfairLock(initialState: Shared())

    init(layer: CAMetalLayer) {
        self.layer = layer
    }

    var drawableSize: CGSize {
        get { shared.withLock { $0.drawableSize } }
        set { shared.withLock { $0.drawableSize = newValue } }
    }

    /// ウィンドウに載っているときだけ描く（載っていないと nextDrawable が待たされる）
    var isVisible: Bool {
        get { shared.withLock { $0.isVisible } }
        set { shared.withLock { $0.isVisible = newValue } }
    }

    var scaleMode: ScaleMode {
        get { shared.withLock { $0.scaleMode } }
        set { shared.withLock { $0.scaleMode = newValue } }
    }
}
