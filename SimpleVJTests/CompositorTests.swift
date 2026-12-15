import CoreImage
import Testing
@testable import SimpleVJ

struct CompositorTests {
    private let red = SolidSource(color: CIColor(red: 1, green: 0, blue: 0))
    private let blue = SolidSource(color: CIColor(red: 0, green: 0, blue: 1))

    private func centerPixel(_ state: PipelineState) -> [UInt8] {
        let image = Compositor.compose(state, time: 0)
        let size = state.resolution.size
        return pixel(image, x: size.width / 2, y: size.height / 2)
    }

    @Test("出力は処理解像度の枠ちょうどになる", arguments: ProcessingResolution.allCases)
    func outputExtent(resolution: ProcessingResolution) {
        var state = PipelineState()
        state.resolution = resolution
        state.deckA = red
        state.deckAEffects = [ExpandEffect()]
        state.masterEffects = [ExpandEffect()]
        #expect(Compositor.compose(state, time: 0).extent == resolution.canvas)
    }

    @Test("デッキが空なら黒になる")
    func emptyDecksAreBlack() {
        var state = PipelineState()
        #expect(isClose(centerPixel(state), (0, 0, 0)))
        state.deckA = EmptySource()
        #expect(isClose(centerPixel(state), (0, 0, 0)))
    }

    @Test("クロスフェーダーが 0 なら A、1 なら B、0.5 なら半々")
    func crossfade() {
        var state = PipelineState()
        state.deckA = red
        state.deckB = blue

        state.crossfade = 0
        #expect(isClose(centerPixel(state), (255, 0, 0)))
        state.crossfade = 1
        #expect(isClose(centerPixel(state), (0, 0, 255)))
        state.crossfade = 0.5
        #expect(isClose(centerPixel(state), (128, 0, 128)))
    }

    @Test("クロスフェーダーの範囲外の値は端に丸める")
    func crossfadeIsClamped() {
        var state = PipelineState()
        state.deckA = red
        state.deckB = blue
        state.crossfade = -3
        #expect(isClose(centerPixel(state), (255, 0, 0)))
        state.crossfade = 8
        #expect(isClose(centerPixel(state), (0, 0, 255)))
    }

    @Test("マスターの明るさ: 0 でブラックアウト、0.5 で半分")
    func masterBrightness() {
        var state = PipelineState()
        state.deckA = SolidSource(color: CIColor(red: 1, green: 1, blue: 1))

        state.masterBrightness = 0
        #expect(isClose(centerPixel(state), (0, 0, 0)))
        state.masterBrightness = 0.5
        #expect(isClose(centerPixel(state), (128, 128, 128)))
        state.masterBrightness = 1
        #expect(isClose(centerPixel(state), (255, 255, 255)))
    }

    @Test("エフェクトはデッキ → マスターの順に、チェーンの並び順でかかる")
    func effectOrder() {
        let green = CIColor(red: 0, green: 1, blue: 0)
        let yellow = CIColor(red: 1, green: 1, blue: 0)
        var state = PipelineState()
        state.deckA = red

        // デッキのチェーンは後の段が勝つ
        state.deckAEffects = [ReplaceColorEffect(color: green), ReplaceColorEffect(color: yellow)]
        #expect(isClose(centerPixel(state), (255, 255, 0)))

        // マスターのエフェクトはデッキのエフェクトの後にかかる
        state.masterEffects = [ReplaceColorEffect(color: green)]
        #expect(isClose(centerPixel(state), (0, 255, 0)))
    }

    @Test("B だけにかけたエフェクトは A に影響しない")
    func deckEffectsAreIndependent() {
        var state = PipelineState()
        state.deckA = red
        state.deckB = blue
        state.deckBEffects = [ReplaceColorEffect(color: CIColor(red: 0, green: 1, blue: 0))]
        state.crossfade = 0
        #expect(isClose(centerPixel(state), (255, 0, 0)))
        state.crossfade = 1
        #expect(isClose(centerPixel(state), (0, 255, 0)))
    }
}
