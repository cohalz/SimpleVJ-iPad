import CoreImage
import Metal
import QuartzCore
import os

/// レンダーループ。専用スレッドの CADisplayLink で毎フレーム次を行う。
/// 1. PipelineState の写しから Compositor でマスター映像を組み立てる
/// 2. 処理解像度の出力テクスチャに描く
/// 3. 出力テクスチャを、登録された表示先（OutputTarget）それぞれに収めて表示する
///
/// UI スレッドとは別のスレッドで描くので、UI の操作が重くても描画は止まらない。
/// CADisplayLink は target（このオブジェクト）を保持し続けるので、Renderer はアプリの間ずっと 1 つだけ使う。
final class Renderer: NSObject, @unchecked Sendable {
    let device: any MTLDevice
    private let commandQueue: any MTLCommandQueue
    private let context: CIContext
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private let startTime = CACurrentMediaTime()

    let frameGate = FrameGate(maxInFlight: 1)
    private let state = OSAllocatedUnfairLock(initialState: PipelineState())
    private let outputs = OSAllocatedUnfairLock(initialState: [WeakTarget]())
    private let preferredFPS = OSAllocatedUnfairLock(initialState: 30)

    // ここから下はレンダースレッドだけが触る
    private var renderThread: Thread?
    private var displayLink: CADisplayLink?
    private var outputTexture: (any MTLTexture)?

    /// Metal が使えない環境では nil を返す
    init?(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()) {
        guard let device, let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.commandQueue = queue
        // 動画を毎フレーム描くので、中間結果のキャッシュは持たない（メモリが増え続けるのを防ぐ）
        self.context = CIContext(mtlCommandQueue: queue, options: [
            .cacheIntermediates: false,
            .name: "SimpleVJ.Renderer",
        ])
        super.init()
    }

    // MARK: - 状態の更新（どのスレッドからでも呼べる）

    func updateState(_ body: @Sendable (inout PipelineState) -> Void) {
        state.withLock { body(&$0) }
    }

    var currentState: PipelineState {
        state.withLock { $0 }
    }

    func addOutput(_ target: OutputTarget) {
        outputs.withLock { list in
            list.removeAll { $0.target == nil || $0.target === target }
            list.append(WeakTarget(target: target))
        }
    }

    func removeOutput(_ target: OutputTarget) {
        outputs.withLock { list in
            list.removeAll { $0.target == nil || $0.target === target }
        }
    }

    /// メモリ警告のときに呼ぶ。Core Image が持っている中間結果などのキャッシュを捨てる。
    /// （出力テクスチャは毎フレーム使うので残す）
    func purgeCaches() {
        context.clearCaches()
    }

    /// 登録中の表示先の数（テスト用）
    var outputCount: Int {
        outputs.withLock { list in list.filter { $0.target != nil }.count }
    }

    // MARK: - レンダーループの開始・一時停止

    /// フレームレート（設定の 30 / 60）。動いている途中で変えてもよい。
    var frameRate: Int {
        preferredFPS.withLock { $0 }
    }

    func setFrameRate(_ fps: Int) {
        preferredFPS.withLock { $0 = max(1, fps) }
        if let renderThread {
            perform(#selector(updateFrameRateOnRenderThread), on: renderThread, with: nil, waitUntilDone: false)
        }
    }

    /// レンダースレッドを立ち上げる。2 回目以降の呼び出しでは一時停止を解除するだけ。
    func start() {
        if let renderThread {
            perform(#selector(resumeOnRenderThread), on: renderThread, with: nil, waitUntilDone: false)
            return
        }
        let thread = Thread { [weak self] in
            self?.runRenderLoop()
        }
        thread.name = "SimpleVJ.render"
        thread.qualityOfService = .userInteractive
        renderThread = thread
        thread.start()
    }

    /// バックグラウンドでは GPU を使えないので、アプリが前面にないときは止める
    func pause() {
        guard let renderThread else { return }
        perform(#selector(pauseOnRenderThread), on: renderThread, with: nil, waitUntilDone: false)
    }

    private func runRenderLoop() {
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        applyFrameRate(to: link)
        link.add(to: .current, forMode: .default)
        displayLink = link
        // CADisplayLink が入力源になっているので、このループは発火を待って眠る
        while true {
            RunLoop.current.run(mode: .default, before: .distantFuture)
        }
    }

    @objc private func resumeOnRenderThread() {
        guard let displayLink else { return }
        applyFrameRate(to: displayLink)
        displayLink.isPaused = false
    }

    @objc private func pauseOnRenderThread() {
        displayLink?.isPaused = true
    }

    @objc private func updateFrameRateOnRenderThread() {
        guard let displayLink else { return }
        applyFrameRate(to: displayLink)
    }

    private func applyFrameRate(to link: CADisplayLink) {
        let fps = Float(preferredFPS.withLock { $0 })
        link.preferredFrameRateRange = CAFrameRateRange(minimum: fps, maximum: fps, preferred: fps)
    }

    // MARK: - 1 フレームの描画

    @objc private func tick(_ link: CADisplayLink) {
        autoreleasepool {
            renderFrame(hostTime: link.targetTimestamp)
        }
    }

    private func renderFrame(hostTime: TimeInterval) {
        let time = hostTime - startTime
        // 前のフレームの GPU 処理が終わっていなければ、待たずにこのフレームを飛ばす
        guard frameGate.tryEnter() else { return }

        var snapshot = currentState
        // BPM の自動切り替え中は、このフレームの時刻からクロスフェーダーの値を求める
        snapshot.crossfade = snapshot.effectiveCrossfade(at: hostTime)
        // 拍に合わせて動くエフェクトのために、このフレームの拍の位置を入れる
        snapshot.currentBeat = snapshot.beatClock?.beatPosition(at: hostTime)
        let size = snapshot.resolution.size
        guard let texture = outputTexture(size: size),
              let commandBuffer = commandQueue.makeCommandBuffer()
        else {
            frameGate.leave()
            return
        }

        // マスター映像を出力テクスチャに描く
        let master = Compositor.compose(snapshot, time: time)
        TextureIO.render(master, to: texture, context: context, commandBuffer: commandBuffer, colorSpace: colorSpace)

        // 出力テクスチャを各表示先に収める
        let masterFromTexture = TextureIO.image(from: texture, colorSpace: colorSpace)
        for target in liveOutputs() {
            present(masterFromTexture, to: target, commandBuffer: commandBuffer)
        }

        commandBuffer.addCompletedHandler { [frameGate] _ in
            frameGate.leave()
        }
        commandBuffer.commit()
    }

    private func present(_ image: CIImage, to target: OutputTarget, commandBuffer: any MTLCommandBuffer) {
        let size = target.drawableSize
        guard target.isVisible, size.width > 0, size.height > 0,
              let drawable = target.layer.nextDrawable()
        else { return }

        let fitted = ImageFitting.fitted(image, into: size, mode: target.scaleMode)
        // CIRenderDestination は Core Image の座標（原点が左下）を drawable の向きに合わせて書くので、
        // 上下の反転は要らない
        let destination = CIRenderDestination(mtlTexture: drawable.texture, commandBuffer: commandBuffer)
        destination.colorSpace = colorSpace
        _ = try? context.startTask(toRender: fitted, from: CGRect(origin: .zero, size: size), to: destination, at: .zero)
        commandBuffer.present(drawable)
    }

    private func liveOutputs() -> [OutputTarget] {
        outputs.withLock { list in
            list.removeAll { $0.target == nil }
            return list.compactMap(\.target)
        }
    }

    /// 処理解像度が変わったときだけ作り直す
    private func outputTexture(size: CGSize) -> (any MTLTexture)? {
        let width = Int(size.width)
        let height = Int(size.height)
        if let outputTexture, outputTexture.width == width, outputTexture.height == height {
            return outputTexture
        }
        outputTexture = TextureIO.makeTexture(device: device, width: width, height: height)
        return outputTexture
    }
}

/// 表示先を弱参照で持つ（ビューが消えたら自動で外れる）
private struct WeakTarget {
    weak var target: OutputTarget?
}

/// 出力テクスチャの作成・書き込み・読み出し。テストからも使う。
enum TextureIO {
    static func makeTexture(device: any MTLDevice, width: Int, height: Int) -> (any MTLTexture)? {
        guard width > 0, height > 0 else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
        )
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }

    /// `image` の (0, 0, width, height) をテクスチャに描く
    static func render(
        _ image: CIImage,
        to texture: any MTLTexture,
        context: CIContext,
        commandBuffer: any MTLCommandBuffer,
        colorSpace: CGColorSpace
    ) {
        let bounds = CGRect(x: 0, y: 0, width: texture.width, height: texture.height)
        context.render(image, to: texture, commandBuffer: commandBuffer, bounds: bounds, colorSpace: colorSpace)
    }

    /// `render` で書いたテクスチャを、書いたときと同じ向きの CIImage として読む
    static func image(from texture: any MTLTexture, colorSpace: CGColorSpace) -> CIImage {
        CIImage(mtlTexture: texture, options: [.colorSpace: colorSpace]) ?? CIImage(color: .black)
            .cropped(to: CGRect(x: 0, y: 0, width: texture.width, height: texture.height))
    }
}
