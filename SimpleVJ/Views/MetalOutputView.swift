import SwiftUI
import UIKit
import QuartzCore

/// マスター映像を表示する UIView。描画は Renderer がレンダースレッドから行い、
/// このビューは CAMetalLayer の大きさと表示状態を OutputTarget に伝えるだけ。
/// Step 7 の外部ディスプレイでも同じビューを使う。
final class MetalOutputView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }

    /// Renderer に渡す表示先。このビュー自身の CAMetalLayer を持つ
    private(set) lazy var target = OutputTarget(layer: metalLayer)

    init(device: any MTLDevice, scaleMode: ScaleMode) {
        super.init(frame: .zero)
        configure(device: device, scaleMode: scaleMode)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private var metalLayer: CAMetalLayer {
        // layerClass で CAMetalLayer を指定しているので必ずこの型になる
        layer as! CAMetalLayer
    }

    private func configure(device: any MTLDevice, scaleMode: ScaleMode) {
        metalLayer.device = device
        metalLayer.pixelFormat = .bgra8Unorm
        // Core Image が compute で書き込むので false にする
        metalLayer.framebufferOnly = false
        metalLayer.maximumDrawableCount = 3
        metalLayer.allowsNextDrawableTimeout = true
        backgroundColor = .black
        isOpaque = true
        target.scaleMode = scaleMode
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // 外部ディスプレイのウィンドウでは、そのディスプレイの倍率を使う
        let scale = window?.windowScene?.screen.scale ?? traitCollection.displayScale
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = size
        target.drawableSize = size
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        target.isVisible = window != nil
        setNeedsLayout()
    }
}

/// SwiftUI からプレビューとして使うためのラッパー
struct OutputPreview: UIViewRepresentable {
    let renderer: Renderer
    var scaleMode: ScaleMode = .fit

    func makeUIView(context: Context) -> MetalOutputView {
        let view = MetalOutputView(device: renderer.device, scaleMode: scaleMode)
        renderer.addOutput(view.target)
        return view
    }

    func updateUIView(_ view: MetalOutputView, context: Context) {
        view.target.scaleMode = scaleMode
    }

    static func dismantleUIView(_ view: MetalOutputView, coordinator: ()) {
        view.target.isVisible = false
    }
}
