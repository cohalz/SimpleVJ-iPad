import CoreImage
import Foundation
import Testing
@testable import SimpleVJ

struct LogoBounceTests {
    private let canvas = CGSize(width: 1280, height: 720)

    @Test("大きさは X で 20〜80%")
    func scale() {
        #expect(EffectKind.logoBounceLayout(time: 0, canvas: canvas, size: 0, speed: 0.5).scale == 0.2)
        #expect(EffectKind.logoBounceLayout(time: 0, canvas: canvas, size: 1, speed: 0.5).scale == 0.8)
        #expect(abs(EffectKind.logoBounceLayout(time: 0, canvas: canvas, size: 0.25, speed: 0.5).scale - 0.35) < 1e-9)
    }

    @Test("どの時刻でも、素材は画面の中に収まる", arguments: stride(from: 0.0, through: 60.0, by: 0.37).map { $0 })
    func staysInside(time: Double) {
        let layout = EffectKind.logoBounceLayout(time: time, canvas: canvas, size: 0.25, speed: 0.8)
        let width = canvas.width * layout.scale
        let height = canvas.height * layout.scale
        #expect(layout.origin.x >= -0.001)
        #expect(layout.origin.y >= -0.001)
        #expect(layout.origin.x + width <= canvas.width + 0.001)
        #expect(layout.origin.y + height <= canvas.height + 0.001)
    }

    @Test("斜め 45°（縦も横も同じ速さ）で動く")
    func diagonal() {
        // 端に当たっていない短い時間では、縦横に同じだけ進む
        let a = EffectKind.logoBounceLayout(time: 0.0, canvas: canvas, size: 0.25, speed: 0)
        let b = EffectKind.logoBounceLayout(time: 0.1, canvas: canvas, size: 0.25, speed: 0)
        #expect(abs((b.origin.x - a.origin.x) - (b.origin.y - a.origin.y)) < 0.001)
        #expect(b.origin.x > a.origin.x)
    }

    @Test("端に当たると跳ね返って向きが変わり、当たった回数が増える")
    func bouncesAtWall() {
        // 横の往復の長さ = 1280 × (1 - 0.35) = 832、初めの位置 = 832 × 0.3 = 249.6
        // 速さ 0.05 + 0.55 × 0 = 幅の 5% = 64 px/秒 → 右の端に当たるのは (832 - 249.6) / 64 ≒ 9.1 秒後
        let before = EffectKind.logoBounceLayout(time: 9.0, canvas: canvas, size: 0.25, speed: 0)
        let after = EffectKind.logoBounceLayout(time: 9.3, canvas: canvas, size: 0.25, speed: 0)
        #expect(before.origin.x < 832 && after.origin.x < 832)
        #expect(after.origin.x < before.origin.x + 64 * 0.3, "当たったあとは左へ戻る")
        #expect(after.bounces > before.bounces)
    }

    @Test("位置は時刻だけで決まる（同じ時刻なら同じ位置。フレームを飛ばしてもずれない）")
    func deterministic() {
        let a = EffectKind.logoBounceLayout(time: 12.34, canvas: canvas, size: 0.4, speed: 0.6)
        let b = EffectKind.logoBounceLayout(time: 12.34, canvas: canvas, size: 0.4, speed: 0.6)
        #expect(a.origin == b.origin)
        #expect(a.bounces == b.bounces)
    }

    @Test("色の変化: Z が 0 なら塗らず、当たるたびに色相を Z の半分ずつ進める")
    func tintHue() throws {
        #expect(EffectKind.logoBounceTintHue(bounces: 5, amount: 0) == nil)
        #expect(EffectKind.logoBounceTintHue(bounces: 0, amount: 0.5) == 0, "最初は赤")
        #expect(try #require(EffectKind.logoBounceTintHue(bounces: 1, amount: 0.5)) == 0.25)
        #expect(try #require(EffectKind.logoBounceTintHue(bounces: 1, amount: 1)) == 0.5)
        #expect(try #require(EffectKind.logoBounceTintHue(bounces: 2, amount: 1)) == 0, "Z が 1 なら 2 回で 1 周")
        #expect(try #require(EffectKind.logoBounceTintHue(bounces: 7, amount: 0.5)) == 0.75)
    }

    @Test("塗り替え: 白はちょうどその色、黒は黒のまま、透明は透明のまま")
    func tint() {
        let rect = CGRect(x: 0, y: 0, width: 10, height: 10)
        let cyan = CIColor(red: 0, green: 1, blue: 1)
        let white = EffectKind.tint(CIImage(color: .white).cropped(to: rect), with: cyan)
        #expect(isClose(pixel(white, x: 5, y: 5), (0, 255, 255)))
        let black = EffectKind.tint(CIImage(color: .black).cropped(to: rect), with: cyan)
        #expect(isClose(pixel(black, x: 5, y: 5), (0, 0, 0)))
        let clear = EffectKind.tint(CIImage.clear.cropped(to: rect), with: cyan)
        #expect(pixel(clear, x: 5, y: 5)[3] == 0)
    }

    @Test("塗り替え: ピンクのロゴも暗くならず、その色そのものになる")
    func tintKeepsVividColors() {
        let rect = CGRect(x: 0, y: 0, width: 10, height: 10)
        let pink = CIImage(color: CIColor(red: 1, green: 0.3, blue: 0.75)).cropped(to: rect)
        let output = EffectKind.tint(pink, with: CIColor(red: 0, green: 1, blue: 1))
        #expect(isClose(pixel(output, x: 5, y: 5), (0, 255, 255)))
    }

    @Test("白いロゴでも、端に当たると色が変わる")
    func whiteLogoChangesColor() throws {
        let white = CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: canvas))
        let parameters = EffectParameters(x: 0.25, y: 0.3, z: 0.5)
        // 当たった回数が違う 2 つの時刻を探す
        let first = EffectKind.logoBounceLayout(time: 0, canvas: canvas, size: 0.25, speed: 0.3)
        var later = 0.5
        while EffectKind.logoBounceLayout(time: later, canvas: canvas, size: 0.25, speed: 0.3).bounces == first.bounces, later < 60 {
            later += 0.5
        }
        func centerColor(_ time: TimeInterval) -> [UInt8] {
            let layout = EffectKind.logoBounceLayout(time: time, canvas: canvas, size: 0.25, speed: 0.3)
            let output = EffectKind.logoBounce.apply(to: white, parameters: parameters, context: EffectContext(time: time))
            let center = CGPoint(x: layout.origin.x + canvas.width * layout.scale / 2, y: layout.origin.y + canvas.height * layout.scale / 2)
            return pixel(output, x: center.x, y: center.y)
        }
        let before = centerColor(0)
        let after = centerColor(later)
        #expect(isClose(before, (255, 0, 0)), "最初は赤: \(before)")
        #expect(!isClose(after, (255, 0, 0)), "当たった後は別の色: \(after)")
        #expect(!isClose(after, (255, 255, 255)), "白のままではない: \(after)")
    }

    @Test("素材のある所以外は透明になり、範囲は元のまま")
    func transparentAroundAndSameExtent() {
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(origin: .zero, size: canvas))
        let parameters = EffectParameters(x: 0.25, y: 0.3, z: 0)
        let output = EffectKind.logoBounce.apply(to: red, parameters: parameters, context: EffectContext(time: 3))
        #expect(output.extent == CGRect(origin: .zero, size: canvas))

        let layout = EffectKind.logoBounceLayout(time: 3, canvas: canvas, size: 0.25, speed: 0.3)
        let center = CGPoint(x: layout.origin.x + canvas.width * layout.scale / 2, y: layout.origin.y + canvas.height * layout.scale / 2)
        let inside = pixel(output, x: center.x, y: center.y)
        #expect(isClose(inside, (255, 0, 0)), "素材のある所は赤: \(inside)")
        // 素材から一番遠い角は透明
        let farX: CGFloat = center.x < canvas.width / 2 ? canvas.width - 2 : 2
        let farY: CGFloat = center.y < canvas.height / 2 ? canvas.height - 2 : 2
        #expect(pixel(output, x: farX, y: farY)[3] == 0)
    }

    @Test("オーバーレイにかけると、空いた所から下の映像が見える")
    func overlayShowsDeckBehind() {
        var state = PipelineState()
        state.deckA = SolidSource(color: CIColor(red: 0, green: 0, blue: 1))
        state.overlays[0].source = SolidSource(color: CIColor(red: 1, green: 1, blue: 1), size: CGSize(width: 1280, height: 720))
        state.overlays[0].effects = [ConfiguredEffect(kind: .logoBounce, parameters: EffectParameters(x: 0, y: 0, z: 0))]
        let output = Compositor.compose(state, time: 0)

        let layout = EffectKind.logoBounceLayout(time: 0, canvas: canvas, size: 0, speed: 0)
        let center = CGPoint(x: layout.origin.x + 128, y: layout.origin.y + 72)
        #expect(isClose(pixel(output, x: center.x, y: center.y), (255, 255, 255)), "動いている白い素材")
        let farX: CGFloat = center.x < 640 ? 1270 : 10
        #expect(isClose(pixel(output, x: farX, y: 360), (0, 0, 255)), "まわりは下のデッキの青")
    }

    @Test("時間が渡されないときは、0 秒の位置で止まって表示する（落ちない）")
    func noTime() {
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(origin: .zero, size: canvas))
        let output = EffectKind.logoBounce.apply(to: red, parameters: EffectKind.logoBounce.defaultParameters, context: .none)
        #expect(output.extent == CGRect(origin: .zero, size: canvas))
    }

    @Test("選択画面の「形・歪み」に並ぶ")
    func catalog() {
        let shape = EffectCatalog.categories.first { $0.name == "形・歪み" }
        #expect(shape?.kinds.contains(.logoBounce) == true)
    }
}
