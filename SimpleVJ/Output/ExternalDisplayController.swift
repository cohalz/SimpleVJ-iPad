import CoreGraphics
import Observation

/// 外部ディスプレイ（HDMI・AirPlay）への出力の状態。
/// 外部ディスプレイ用のシーンが接続・切断を知らせ、操作画面は状態の表示と Fit/Fill の切り替えに使う。
@MainActor
@Observable
final class ExternalDisplayController {
    private(set) var isConnected = false
    /// 外部ディスプレイの解像度（ピクセル）
    private(set) var resolution: CGSize?

    /// 外部ディスプレイへの収め方。ディスプレイをつなぎ直しても引き継ぐ。
    var scaleMode: ScaleMode = .fit {
        didSet { target?.scaleMode = scaleMode }
    }

    @ObservationIgnored private let renderer: Renderer?
    @ObservationIgnored private weak var target: OutputTarget?

    init(renderer: Renderer?) {
        self.renderer = renderer
    }

    /// 外部ディスプレイのシーンがつながったときに呼ぶ
    func connect(target: OutputTarget, resolution: CGSize) {
        // 前の表示先が残っていれば外してからつなぐ（抜き差しが速いときに二重に描かないように）
        disconnect()
        target.scaleMode = scaleMode
        self.target = target
        renderer?.addOutput(target)
        self.resolution = resolution
        isConnected = true
    }

    /// 外部ディスプレイのシーンが切れたときに呼ぶ。つながっていなければ何もしない。
    func disconnect() {
        if let target {
            // レンダースレッドが切れたディスプレイの drawable を待たないよう、先に描画対象から外す
            target.isVisible = false
            renderer?.removeOutput(target)
        }
        target = nil
        resolution = nil
        isConnected = false
    }

    /// 接続中の表示先（テスト用）
    var currentTarget: OutputTarget? { target }
}
