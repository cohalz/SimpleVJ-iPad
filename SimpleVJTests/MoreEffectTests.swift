import CoreImage
import Foundation
import Testing
@testable import SimpleVJ

struct MoreEffectTests {
    private let canvas = CGRect(x: 0, y: 0, width: 320, height: 180)

    private func solid(_ r: Double, _ g: Double, _ b: Double) -> CIImage {
        CIImage(color: CIColor(red: r, green: g, blue: b)).cropped(to: canvas)
    }

    @Test("エフェクトは 30 種類で、どれも選択画面に 1 回ずつ並ぶ")
    func count() {
        #expect(EffectKind.allCases.count == 30)
        let listed = EffectCatalog.categories.flatMap(\.kinds)
        #expect(listed.count == 30)
        #expect(Set(listed) == Set(EffectKind.allCases))
    }

    @Test("新しいエフェクトも、透明な部分を持つ素材（オーバーレイ）で範囲が崩れず落ちない", arguments: EffectKind.allCases)
    func transparentInput(kind: EffectKind) {
        let square = CIImage(color: CIColor(red: 1, green: 1, blue: 1))
            .cropped(to: CGRect(x: 110, y: 40, width: 100, height: 100))
            .composited(over: CIImage.clear.cropped(to: canvas))
        let output = kind.apply(to: square, parameters: kind.defaultParameters, context: EffectContext(beat: 0.1, time: 2))
        #expect(output.extent == canvas, "\(kind)")
        _ = pixel(output, x: 160, y: 90)
    }

    @Test("RGB ずらし: 白い縦線の赤は右、青は左にずれる")
    func rgbSplit() {
        // 真ん中に幅 10 の白い縦線
        let line = CIImage(color: CIColor(red: 1, green: 1, blue: 1))
            .cropped(to: CGRect(x: 155, y: 0, width: 10, height: 180))
            .composited(over: solid(0, 0, 0))
        // ずらす量 = 40 × (180 / 720) × X。X = 1 で 10 ピクセル、向き 0（右）
        let output = EffectKind.rgbSplit.apply(to: line, parameters: EffectParameters(x: 1, y: 0, z: 0.5))
        let right = pixel(output, x: 168, y: 90)
        let left = pixel(output, x: 150, y: 90)
        #expect(right[0] > 200 && right[2] < 50, "右には赤だけ: \(right)")
        #expect(left[2] > 200 && left[0] < 50, "左には青だけ: \(left)")
    }

    @Test("RGB ずらし → 色調 → 反転と重ねても、灰色は灰色のまま（真っ白にならない）")
    func rgbSplitThenInvert() {
        var image = solid(0.3, 0.3, 0.3)
        image = EffectKind.rgbSplit.apply(to: image, parameters: EffectKind.rgbSplit.defaultParameters)
        image = EffectKind.colorControls.apply(to: image, parameters: EffectKind.colorControls.defaultParameters)
        image = EffectKind.invert.apply(to: image, parameters: EffectKind.invert.defaultParameters)
        let center = pixel(image, x: 160, y: 90)
        // 0.3 の反転は 0.7 前後（sRGB と線形の違いで多少ずれる）
        #expect(center[0] > 120 && center[0] < 230, "\(center)")
    }

    @Test("ブロックノイズ: 同じ時刻なら同じ見た目、時刻が変わるとずれ方が変わる")
    func blockNoise() {
        let gradientLike = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 320, y: 0),
            "inputColor0": CIColor(red: 0, green: 0, blue: 0), "inputColor1": CIColor(red: 1, green: 1, blue: 1),
        ])!.outputImage!.cropped(to: canvas)
        let p = EffectParameters(x: 1, y: 0.5, z: 1)
        let a1 = EffectKind.blockNoise.apply(to: gradientLike, parameters: p, context: EffectContext(time: 1.0))
        let a2 = EffectKind.blockNoise.apply(to: gradientLike, parameters: p, context: EffectContext(time: 1.0))
        let b = EffectKind.blockNoise.apply(to: gradientLike, parameters: p, context: EffectContext(time: 2.0))
        let rows: [CGFloat] = [5, 30, 60, 90, 120, 150, 175]
        let samplesA1 = rows.map { pixel(a1, x: 160, y: $0)[0] }
        let samplesA2 = rows.map { pixel(a2, x: 160, y: $0)[0] }
        let samplesB = rows.map { pixel(b, x: 160, y: $0)[0] }
        #expect(samplesA1 == samplesA2)
        #expect(samplesA1 != samplesB)
    }

    @Test("ブロックノイズ: ずれる帯の割合が 0 なら何も変えない")
    func blockNoiseOff() {
        let red = solid(1, 0, 0)
        let output = EffectKind.blockNoise.apply(to: red, parameters: EffectParameters(x: 1, y: 0.5, z: 0), context: EffectContext(time: 3))
        #expect(isClose(pixel(output, x: 160, y: 90), (255, 0, 0)))
    }

    @Test("BPM フラッシュ: 拍の頭で明るく、拍の終わりには元に戻る")
    func bpmFlash() {
        let gray = solid(0.3, 0.3, 0.3)
        let p = EffectParameters(x: 1, y: 0.5, z: 0.5)
        let atBeat = pixel(EffectKind.bpmFlash.apply(to: gray, parameters: p, context: EffectContext(beat: 4.0)), x: 160, y: 90)
        let late = pixel(EffectKind.bpmFlash.apply(to: gray, parameters: p, context: EffectContext(beat: 4.95)), x: 160, y: 90)
        #expect(atBeat[0] > 240, "拍の頭は白く光る: \(atBeat)")
        #expect(abs(Int(late[0]) - 77) < 6, "拍の終わりはほぼ元の灰色: \(late)")
    }

    @Test("BPM フラッシュ: 透明な部分は光らない（オーバーレイで画面全体が白くならない）")
    func bpmFlashKeepsTransparency() {
        let clear = CIImage.clear.cropped(to: canvas)
        let output = EffectKind.bpmFlash.apply(to: clear, parameters: EffectParameters(x: 1, y: 0.5, z: 0.5), context: EffectContext(beat: 0))
        #expect(pixel(output, x: 160, y: 90)[3] == 0)
    }

    @Test("拍の強さは、拍の頭で最大、そこから減っていく")
    func beatPulse() {
        #expect(EffectKind.beatPulse(beat: 2.0, amount: 0.8, speed: 0.5) == 0.8)
        #expect(EffectKind.beatPulse(beat: 2.5, amount: 0.8, speed: 0.5) < 0.8)
        #expect(EffectKind.beatPulse(beat: 2.0, amount: 0, speed: 0.5) == 0)
    }

    @Test("拍がないときは、BPM のエフェクトは何もしない", arguments: [EffectKind.bpmFlash, .bpmZoom])
    func noBeat(kind: EffectKind) {
        let red = solid(1, 0, 0)
        let output = kind.apply(to: red, parameters: kind.defaultParameters, context: .none)
        #expect(isClose(pixel(output, x: 160, y: 90), (255, 0, 0)))
    }

    @Test("ポスタリゼーションで色の段階が減る")
    func posterize() {
        // 0〜1 の横のグラデーションを 2 段階にすると、出てくる値は 2 種類ほどになる
        let gradient = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 320, y: 0),
            "inputColor0": CIColor(red: 0, green: 0, blue: 0), "inputColor1": CIColor(red: 1, green: 1, blue: 1),
        ])!.outputImage!.cropped(to: canvas)
        let output = EffectKind.posterize.apply(to: gradient, parameters: EffectParameters(x: 0, y: 0.5, z: 0.5))
        let values = Set(stride(from: 5, to: 320, by: 10).map { pixel(output, x: CGFloat($0), y: 90)[0] / 16 })
        #expect(values.count <= 3, "\(values)")
    }

    @Test("ノイズの値は 0〜1 で、同じ入力なら同じ値")
    func noise() {
        for band in 0..<20 {
            let value = EffectKind.noise(band: band, tick: 7, salt: 1)
            #expect(value >= 0 && value < 1)
            #expect(value == EffectKind.noise(band: band, tick: 7, salt: 1))
        }
    }
}
