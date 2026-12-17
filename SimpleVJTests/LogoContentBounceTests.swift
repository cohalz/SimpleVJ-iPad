import CoreImage
import Foundation
import Testing
@testable import SimpleVJ

/// 透明な 1280×720 の中の `rect` にだけ白い四角があり、絵がある範囲を知らせる素材（文字・ロゴの代わり）
private struct BoundedSquare: FrameSource {
    let rect: CGRect
    var contentBounds: CGRect? { rect }
    func frame(at time: TimeInterval) -> CIImage? {
        CIImage(color: CIColor(red: 1, green: 1, blue: 1))
            .cropped(to: rect)
            .composited(over: CIImage.clear.cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720)))
    }
}

struct LogoContentBounceTests {
    private let canvas = CGSize(width: 1280, height: 720)
    private let content = CGRect(x: 540, y: 310, width: 200, height: 100)
    private let logoBounce = ConfiguredEffect(kind: .logoBounce, parameters: EffectParameters(x: 0, y: 0.5, z: 0))

    private func state(effects: [any ImageEffect]) -> PipelineState {
        var state = PipelineState()
        state.deckA = SolidSource(color: CIColor(red: 0, green: 0, blue: 1))
        state.overlays[0].source = BoundedSquare(rect: content)
        state.overlays[0].effects = effects
        return state
    }

    @Test("絵がある範囲の端が、画面の端まで届いて跳ね返る")
    func reachesEdges() {
        let times = stride(from: 0.0, through: 30.0, by: 0.01)
        let layouts = times.map { EffectKind.logoBounceContentLayout(time: $0, canvas: canvas, content: content.size, speed: 0.5) }
        let xs = layouts.map(\.origin.x)
        let ys = layouts.map(\.origin.y)
        #expect(xs.min()! < 5, "左の端に当たる")
        #expect(xs.max()! > canvas.width - content.width - 5, "右の端に当たる")
        #expect(ys.min()! < 5, "下の端に当たる")
        #expect(ys.max()! > canvas.height - content.height - 5, "上の端に当たる")
        #expect(xs.allSatisfy { $0 >= -0.001 && $0 <= canvas.width - content.width + 0.001 })
        #expect(ys.allSatisfy { $0 >= -0.001 && $0 <= canvas.height - content.height + 0.001 })
        #expect(layouts.last!.bounces > 4)
    }

    @Test("絵がある範囲だけを、元の大きさのまま動かす（「大きさ」は使わない）", arguments: [0.0, 1.3, 4.7, 12.0])
    func movesContentAtOriginalSize(time: Double) {
        let output = Compositor.compose(state(effects: [logoBounce]), time: time)
        let origin = EffectKind.logoBounceContentLayout(time: time, canvas: canvas, content: content.size, speed: 0.5).origin
        #expect(isClose(pixel(output, x: origin.x + 5, y: origin.y + 5), (255, 255, 255)), "左下の角の内側は白")
        #expect(isClose(pixel(output, x: origin.x + 195, y: origin.y + 95), (255, 255, 255)), "右上の角の内側は白（縮んでいない）")
        if origin.x + 210 < canvas.width {
            #expect(isClose(pixel(output, x: origin.x + 210, y: origin.y + 50), (0, 0, 255)), "右の外は下のデッキの青")
        }
    }

    @Test("範囲が分からない素材は、今までどおり画面全体を縮めて動かす")
    func withoutBoundsScalesWholeFrame() {
        var state = PipelineState()
        state.overlays[0].source = SolidSource(color: CIColor(red: 1, green: 1, blue: 1), size: canvas)
        state.overlays[0].effects = [logoBounce]
        let output = Compositor.compose(state, time: 2)
        let layout = EffectKind.logoBounceLayout(time: 2, canvas: canvas, size: 0, speed: 0.5)
        #expect(isClose(pixel(output, x: layout.origin.x + 128, y: layout.origin.y + 72), (255, 255, 255)))
    }

    @Test("色だけを変える段のあとは範囲を使い、形を変える段のあとは使わない")
    func layoutChangingEffectDropsBounds() {
        let time = 3.0
        let origin = EffectKind.logoBounceContentLayout(time: time, canvas: canvas, content: content.size, speed: 0.5).origin
        let colorFirst = Compositor.compose(state(effects: [ConfiguredEffect(kind: .monochrome, parameters: EffectKind.monochrome.defaultParameters), logoBounce]), time: time)
        let moved = pixel(colorFirst, x: origin.x + 100, y: origin.y + 50)
        #expect(Int(moved[0]) + Int(moved[1]) > 200, "範囲を使って動いた所に絵がある（下のデッキの青ではない）: \(moved)")

        #expect(EffectKind.mirror.preservesLayout == false)
        #expect(EffectKind.invert.preservesLayout == true)
        var context = EffectContext(time: time, contentRect: content)
        let viaCompositor = Compositor.applyEffects(
            [ConfiguredEffect(kind: .mirror, parameters: EffectParameters(x: 0, y: 0, z: 0)), logoBounce],
            to: BoundedSquare(rect: content).frame(at: 0)!,
            canvas: CGRect(origin: .zero, size: canvas),
            context: context
        )
        context.contentRect = nil
        let mirrored = EffectKind.mirror.apply(to: BoundedSquare(rect: content).frame(at: 0)!, parameters: EffectParameters(x: 0, y: 0, z: 0), context: context)
        let expected = EffectKind.logoBounce.apply(to: mirrored, parameters: logoBounce.parameters, context: context)
        let layout = EffectKind.logoBounceLayout(time: time, canvas: canvas, size: 0, speed: 0.5)
        let probe = CGPoint(x: layout.origin.x + 128, y: layout.origin.y + 72)
        #expect(pixel(viaCompositor, x: probe.x, y: probe.y) == pixel(expected, x: probe.x, y: probe.y), "鏡のあとは画面全体を縮める動きになる")
    }

    @Test("文字の素材は、文字のある範囲を左下が原点の座標で知らせる")
    func textBounds() async throws {
        let spec = TextSpec(text: "DJ NAME", sizeRatio: 0.1, position: .bottomLeading)
        let source = try await TextSource.open(spec, maxLongSide: 1280, transparent: true)
        let bounds = try #require(source.contentBounds)
        #expect(bounds.minX < 100)
        #expect(bounds.minY < 100, "下寄せなので、左下が原点の座標では y が小さい")
        #expect(bounds.height < 720 * 0.25)
        // 範囲の外に文字が描かれていない
        let image = try #require(source.frame(at: 0))
        #expect(pixel(image, x: bounds.maxX + 20, y: bounds.midY)[3] == 0)
        #expect(pixel(image, x: bounds.midX, y: bounds.maxY + 20)[3] == 0)
    }

    @Test("ロゴの素材は、ロゴのある範囲を知らせる")
    func logoBounds() async throws {
        var spec = LogoSpec()
        spec.position = .topTrailing
        spec.sizeRatio = 0.3
        let source = try await LogoSource.open(spec, maxLongSide: 1280, transparent: true)
        let bounds = try #require(source.contentBounds)
        #expect(bounds.maxX > 1180)
        #expect(bounds.maxY > 620, "上寄せなので、左下が原点の座標では y が大きい")
        #expect(abs(bounds.width - 1280 * 0.3) < 20)
    }

    @Test("空の範囲や画像の外は範囲にしない")
    func boundsHelper() {
        #expect(ContentBounds.fromTopLeft(.zero, imageSize: canvas) == nil)
        let rect = ContentBounds.fromTopLeft(CGRect(x: 0, y: 0, width: 100, height: 50), imageSize: canvas, paddingRatio: 0)
        #expect(rect == CGRect(x: 0, y: 670, width: 100, height: 50))
        let padded = ContentBounds.fromTopLeft(CGRect(x: 0, y: 0, width: 100, height: 50), imageSize: canvas)
        #expect(padded?.minX == 0, "画像の外には広げない")
    }
}
