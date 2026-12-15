import CoreImage
import CoreImage.CIFilterBuiltins

/// デッキ A/B → デッキごとのエフェクト → ミックス → マスターエフェクト → 明るさ、の順に
/// 1 フレーム分の CIImage を組み立てる。実際の描画（GPU の処理）は Renderer が行う。
enum Compositor {
    /// 戻り値の extent は必ず処理解像度の枠 (0, 0, width, height) になる。
    static func compose(_ state: PipelineState, time: TimeInterval) -> CIImage {
        let canvas = state.resolution.canvas
        let black = CIImage(color: .black).cropped(to: canvas)

        let a = deckImage(state.deckA, effects: state.deckAEffects, canvas: canvas, time: time) ?? black
        let b = deckImage(state.deckB, effects: state.deckBEffects, canvas: canvas, time: time) ?? black

        var output = mix(a, b, crossfade: state.crossfade)
        output = applyEffects(state.masterEffects, to: output, canvas: canvas)
        output = applyBrightness(state.masterBrightness, to: output)
        return output.cropped(to: canvas).composited(over: black)
    }

    /// デッキの素材を処理解像度に収め、デッキのエフェクトをかける。素材がなければ nil。
    private static func deckImage(
        _ source: (any FrameSource)?,
        effects: [any ImageEffect],
        canvas: CGRect,
        time: TimeInterval
    ) -> CIImage? {
        guard let frame = source?.frame(at: time) else { return nil }
        let fitted = ImageFitting.fitted(frame, into: canvas.size, mode: .fill)
        return applyEffects(effects, to: fitted, canvas: canvas)
    }

    /// エフェクトを順にかける。ぼかしなどで枠の外に広がった分は切り落とす。
    private static func applyEffects(_ effects: [any ImageEffect], to image: CIImage, canvas: CGRect) -> CIImage {
        effects
            .reduce(image) { partial, effect in effect.apply(to: partial) }
            .cropped(to: canvas)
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
