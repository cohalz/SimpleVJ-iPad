import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// 2 回目に足したエフェクト（色・光・歪み・グリッチ・拍）の中身。
/// どれも戻り値は呼び出し元（EffectKind.apply）が元の範囲に切り抜くので、ここでは範囲を気にしなくてよい。
extension EffectKind {
    // MARK: - 色

    /// 色数を減らす（X: 段階 2〜12）
    func posterize(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let filter = CIFilter.colorPosterize()
        filter.inputImage = image
        filter.levels = Float(lerp2(2, 12, p.x))
        return filter.outputImage
    }

    func thermal(_ image: CIImage) -> CIImage? {
        let filter = CIFilter.thermal()
        filter.inputImage = image
        return filter.outputImage
    }

    func xRay(_ image: CIImage) -> CIImage? {
        let filter = CIFilter.xRay()
        filter.inputImage = image
        return filter.outputImage
    }

    func comic(_ image: CIImage) -> CIImage? {
        let filter = CIFilter.comicEffect()
        filter.inputImage = image.clampedToExtent()
        return filter.outputImage
    }

    /// 四隅を暗くする（X: 強さ、Y: 暗くならない範囲の広さ）
    func vignette(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let extent = image.extent
        let filter = CIFilter.vignetteEffect()
        filter.inputImage = image
        filter.center = CGPoint(x: extent.midX, y: extent.midY)
        filter.radius = Float(max(extent.width, extent.height) / 2 * lerp2(0.2, 1, p.y))
        filter.intensity = Float(p.x)
        filter.falloff = 0.5
        return filter.outputImage
    }

    // MARK: - ぼかし・光

    /// 明るい所がにじんで光る（X: 半径、Y: 強さ）
    func bloom(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let filter = CIFilter.bloom()
        filter.inputImage = image.clampedToExtent()
        filter.radius = Float(lerp2(0, 30, p.x))
        filter.intensity = Float(lerp2(0, 2, p.y))
        return filter.outputImage
    }

    /// 一方向にぶれる（X: 半径、Y: 向き）
    func motionBlur(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let filter = CIFilter.motionBlur()
        filter.inputImage = image.clampedToExtent()
        filter.radius = Float(lerp2(0, 60, p.x))
        filter.angle = Float(p.y * .pi)
        return filter.outputImage
    }

    // MARK: - 形・歪み

    /// 渦状にねじる（XY: 中心、Z: ねじる向きと強さ。真ん中で 0）
    func twirl(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let extent = image.extent
        let filter = CIFilter.twirlDistortion()
        filter.inputImage = image.clampedToExtent()
        filter.center = point2(in: extent, x: p.x, y: p.y)
        filter.radius = Float(max(extent.width, extent.height) * 0.4)
        filter.angle = Float((p.z - 0.5) * 6 * .pi)
        return filter.outputImage
    }

    /// 膨らませる・へこませる（XY: 中心、Z: 強さ。真ん中で 0、右で膨らむ）
    func bulge(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let extent = image.extent
        let filter = CIFilter.bumpDistortion()
        filter.inputImage = image.clampedToExtent()
        filter.center = point2(in: extent, x: p.x, y: p.y)
        filter.radius = Float(max(extent.width, extent.height) * 0.35)
        filter.scale = Float(lerp2(-1, 1, p.z))
        return filter.outputImage
    }

    /// 結晶のような多角形に分ける（X: 大きさ）
    func crystallize(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let filter = CIFilter.crystallize()
        filter.inputImage = image.clampedToExtent()
        filter.radius = Float(lerp2(5, 80, p.x))
        filter.center = CGPoint(x: image.extent.midX, y: image.extent.midY)
        return filter.outputImage
    }

    /// 網点（X: 網点の大きさ、Y: 角度）
    func halftone(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let filter = CIFilter.dotScreen()
        filter.inputImage = image
        filter.center = CGPoint(x: image.extent.midX, y: image.extent.midY)
        filter.width = Float(lerp2(4, 40, p.x))
        filter.angle = Float(p.y * .pi)
        filter.sharpness = 0.7
        return filter.outputImage
    }

    /// 三角形で折り返す万華鏡（XY: 中心、Z: 三角形の大きさ）
    func triangleKaleidoscope(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let extent = image.extent
        let filter = CIFilter.triangleKaleidoscope()
        filter.inputImage = image.clampedToExtent()
        filter.point = point2(in: extent, x: p.x, y: p.y)
        filter.size = Float(lerp2(100, 900, p.z) * extent.height / 720)
        filter.rotation = 0
        filter.decay = 0.85
        return filter.outputImage
    }

    /// 輪郭を光らせる（X: 強さ）
    func edges(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let filter = CIFilter.edges()
        filter.inputImage = image.clampedToExtent()
        filter.intensity = Float(lerp2(1, 20, p.x))
        return filter.outputImage
    }

    // MARK: - グリッチ

    /// 赤と青をずらす（X: ずらす量、Y: 向き）
    func rgbSplit(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let extent = image.extent
        let amount = lerp2(0, 40, p.x) * extent.height / 720
        let angle = p.y * 2 * .pi
        let dx = amount * cos(angle)
        let dy = amount * sin(angle)
        // 各チャンネルだけを残した画像を作り、赤と青を逆向きにずらして重ねる
        func channel(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CIImage {
            let filter = CIFilter.colorMatrix()
            filter.inputImage = image.clampedToExtent()
            filter.rVector = CIVector(x: r, y: 0, z: 0, w: 0)
            filter.gVector = CIVector(x: 0, y: g, z: 0, w: 0)
            filter.bVector = CIVector(x: 0, y: 0, z: b, w: 0)
            filter.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
            return filter.outputImage ?? image
        }
        let red = channel(1, 0, 0).transformed(by: CGAffineTransform(translationX: dx, y: dy))
        let green = channel(0, 1, 0)
        let blue = channel(0, 0, 1).transformed(by: CGAffineTransform(translationX: -dx, y: -dy))
        // 足し算で重ねると不透明度も 3 倍になり、後ろの反転などが真っ白になる。
        // 各チャンネルの最大値で重ねれば、色は (R, G, B)、不透明度は 1 のままになる
        let max1 = CIFilter.maximumCompositing()
        max1.inputImage = red
        max1.backgroundImage = green
        let redGreen = max1.outputImage ?? green
        let max2 = CIFilter.maximumCompositing()
        max2.inputImage = blue
        max2.backgroundImage = redGreen
        // ずらした部分は元の不透明度で切り抜く（オーバーレイの透明な部分を保つ）
        guard let summed = max2.outputImage?.cropped(to: extent) else { return image }
        let mask = CIFilter.blendWithAlphaMask()
        mask.inputImage = summed
        mask.backgroundImage = CIImage.clear.cropped(to: extent)
        mask.maskImage = image
        return mask.outputImage
    }

    /// 横の帯をランダムに左右へずらす。1 秒に 12 回、ずれ方が変わる（X: ずらす量、Y: 帯の数、Z: ずれる帯の割合）
    func blockNoise(_ image: CIImage, _ p: EffectParameters, time: TimeInterval) -> CIImage? {
        let extent = image.extent
        let bands = Int(lerp2(4, 24, p.y).rounded())
        let maxShift = lerp2(0, 0.2, p.x) * extent.width
        let tick = Int((max(time, 0) * 12).rounded(.down))
        let bandHeight = extent.height / CGFloat(bands)
        let source = image.clampedToExtent()
        var output = CIImage.clear.cropped(to: extent)
        for band in 0..<bands {
            let rect = CGRect(x: extent.minX, y: extent.minY + CGFloat(band) * bandHeight, width: extent.width, height: bandHeight.rounded(.up))
            let shifted = Self.noise(band: band, tick: tick, salt: 1) < p.z
            let offset = shifted ? (Self.noise(band: band, tick: tick, salt: 2) * 2 - 1) * maxShift : 0
            let piece = source.transformed(by: CGAffineTransform(translationX: offset, y: 0)).cropped(to: rect)
            output = piece.composited(over: output)
        }
        return output
    }

    /// 帯ごと・時刻ごとに決まる 0〜1 の値（毎回同じ値になるので、同じ時刻なら同じ見た目）
    static func noise(band: Int, tick: Int, salt: Int) -> Double {
        var x = UInt64(bitPattern: Int64(band &* 73_856_093 ^ tick &* 19_349_663 ^ salt &* 83_492_791))
        x ^= x >> 33
        x &*= 0xff51_afd7_ed55_8ccd
        x ^= x >> 33
        x &*= 0xc4ce_b9fe_1a85_ec53
        x ^= x >> 33
        return Double(x % 10_000) / 10_000
    }

    // MARK: - 拍

    /// 拍の頭で白く光り、拍の間に戻る（X: 強さ、Y: 戻る速さ）。拍がないときは何もしない
    func bpmFlash(_ image: CIImage, _ p: EffectParameters, beat: Double?) -> CIImage? {
        guard let beat else { return image }
        let amount = Self.beatPulse(beat: beat, amount: p.x, speed: p.y)
        guard amount > 0.001 else { return image }
        let filter = CIFilter.colorMatrix()
        filter.inputImage = image
        filter.biasVector = CIVector(x: amount, y: amount, z: amount, w: 0)
        return filter.outputImage
    }

    /// 拍の頭でズームブラーが強くなり、拍の間に戻る（X: 強さ、Y: 戻る速さ）
    func bpmZoom(_ image: CIImage, _ p: EffectParameters, beat: Double?) -> CIImage? {
        guard let beat else { return image }
        let amount = Self.beatPulse(beat: beat, amount: p.x, speed: p.y) * 80
        guard amount > 0.5 else { return image }
        let filter = CIFilter.zoomBlur()
        filter.inputImage = image.clampedToExtent()
        filter.center = CGPoint(x: image.extent.midX, y: image.extent.midY)
        filter.amount = Float(amount)
        return filter.outputImage
    }

    /// 拍の頭で `amount`、そこから指数関数で 0 に戻る値
    static func beatPulse(beat: Double, amount: Double, speed: Double) -> Double {
        let phase = beat - beat.rounded(.down)
        let decay = 2 + 10 * min(max(speed, 0), 1)
        return min(max(amount, 0), 1) * exp(-decay * phase)
    }

    // MARK: - 計算

    private func lerp2(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> CGFloat {
        a + (b - a) * CGFloat(min(max(t, 0), 1))
    }

    private func point2(in extent: CGRect, x: Double, y: Double) -> CGPoint {
        CGPoint(x: extent.minX + extent.width * x, y: extent.minY + extent.height * y)
    }
}
