import CoreImage
import CoreImage.CIFilterBuiltins

/// デッキ A/B → デッキごとのエフェクト → ミックス → オーバーレイのレイヤー 1〜3（とそれぞれのエフェクト）を重ねる
/// → マスターエフェクト → 明るさ、の順に 1 フレーム分の CIImage を組み立てる。
/// 実際の描画（GPU の処理）は Renderer が行う。
enum Compositor {
    /// 戻り値の extent は必ず処理解像度の枠 (0, 0, width, height) になる。
    static func compose(_ state: PipelineState, time: TimeInterval) -> CIImage {
        let canvas = state.resolution.canvas
        let black = CIImage(color: .black).cropped(to: canvas)
        let context = EffectContext(beat: state.currentBeat, time: time)

        let a = deckImage(state.deckA, effects: state.deckAEffects, canvas: canvas, time: time, context: context) ?? black
        let b = deckImage(state.deckB, effects: state.deckBEffects, canvas: canvas, time: time, context: context) ?? black

        var output = mix(a, b, crossfade: state.crossfade)
        for layer in state.overlays {
            if let overlay = overlayImage(layer, canvas: canvas, time: time, context: context) {
                output = overlay.composited(over: output)
            }
        }
        output = applyEffects(state.masterEffects, to: output, canvas: canvas, context: context)
        output = applyBrightness(state.masterBrightness, to: output)
        return output.cropped(to: canvas).composited(over: black)
    }

    /// デッキの素材を処理解像度に収め、デッキのエフェクトをかける。素材がなければ nil。
    private static func deckImage(
        _ source: (any FrameSource)?,
        effects: [any ImageEffect],
        canvas: CGRect,
        time: TimeInterval,
        context: EffectContext
    ) -> CIImage? {
        guard let source, let frame = source.frame(at: time, beat: context.beat) else { return nil }
        let fitted = ImageFitting.fitted(frame, into: canvas.size, mode: .fill)
        let context = withContentRect(context, source: source, frame: frame, canvas: canvas)
        return applyEffects(effects, to: fitted, canvas: canvas, context: context)
    }

    /// オーバーレイの 1 枚を処理解像度に収め（透明な部分は透明のまま）、そのレイヤーのエフェクトと不透明度をかける。
    /// 非表示・空・不透明度 0 のときは nil。
    private static func overlayImage(
        _ layer: OverlayLayer,
        canvas: CGRect,
        time: TimeInterval,
        context: EffectContext
    ) -> CIImage? {
        let opacity = min(max(layer.opacity.isFinite ? layer.opacity : 1, 0), 1)
        guard layer.visible, opacity > 0, let source = layer.source, let frame = source.frame(at: time, beat: context.beat) else { return nil }
        let fitted = ImageFitting.fitted(frame, into: canvas.size, mode: .fill, background: nil)
        let context = withContentRect(context, source: source, frame: frame, canvas: canvas)
        let effected = applyEffects(layer.effects, to: fitted, canvas: canvas, context: context)
        guard opacity < 1 else { return effected }
        let filter = CIFilter.colorMatrix()
        filter.inputImage = effected
        filter.aVector = CIVector(x: 0, y: 0, z: 0, w: CGFloat(opacity))
        return filter.outputImage?.cropped(to: canvas) ?? effected
    }

    /// 素材の絵がある範囲を、処理解像度の枠に収めたあとの座標に直して `context` に入れる
    private static func withContentRect(_ context: EffectContext, source: any FrameSource, frame: CIImage, canvas: CGRect) -> EffectContext {
        guard let bounds = source.contentBounds,
              let transform = ImageFitting.transform(from: frame.extent, into: canvas.size, mode: .fill)
        else { return context }
        let rect = bounds.applying(transform).intersection(canvas)
        guard !rect.isNull, !rect.isEmpty else { return context }
        var context = context
        context.contentRect = rect
        return context
    }

    /// エフェクトを順にかける。ぼかしなどで枠の外に広がった分は切り落とす。
    /// 形や位置を変える段のあとは、絵がある範囲がずれるので渡さない
    static func applyEffects(
        _ effects: [any ImageEffect],
        to image: CIImage,
        canvas: CGRect,
        context: EffectContext
    ) -> CIImage {
        var context = context
        var output = image
        for effect in effects {
            output = effect.apply(to: output, context: context)
            if !effect.preservesLayout { context.contentRect = nil }
        }
        return output.cropped(to: canvas)
    }

    private static func mix(_ a: CIImage, _ b: CIImage, crossfade: Double) -> CIImage {
        let t = min(max(crossfade, 0), 1)
        // 端では片方だけを使い、もう片方の処理を省く
        if t <= 0 { return a }
        if t >= 1 { return b }
        let filter = CIFilter.dissolveTransition()
        filter.inputImage = a
        filter.targetImage = b
        filter.time = Float(t)
        return filter.outputImage ?? a
    }

    private static func applyBrightness(_ brightness: Double, to image: CIImage) -> CIImage {
        let v = CGFloat(min(max(brightness, 0), 1))
        if v >= 1 { return image }
        let filter = CIFilter.colorMatrix()
        filter.inputImage = image
        filter.rVector = CIVector(x: v, y: 0, z: 0, w: 0)
        filter.gVector = CIVector(x: 0, y: v, z: 0, w: 0)
        filter.bVector = CIVector(x: 0, y: 0, z: v, w: 0)
        filter.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        return filter.outputImage ?? image
    }
}
