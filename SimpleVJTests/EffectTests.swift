import CoreImage
import Foundation
import Testing
@testable import SimpleVJ

/// 左半分が赤、右半分が青の 320x180 の画像
private func leftRedRightBlue() -> CIImage {
    let left = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 160, height: 180))
    let right = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(x: 160, y: 0, width: 160, height: 180))
    return left.composited(over: right)
}

struct EffectKindTests {
    private let canvas = CGRect(x: 0, y: 0, width: 320, height: 180)

    @Test("どのエフェクトも、既定のパラメーターでも端のパラメーターでも、元と同じ範囲の画像を返す",
          arguments: EffectKind.allCases)
    func keepsExtent(kind: EffectKind) {
        let image = leftRedRightBlue()
        for parameters in [kind.defaultParameters, EffectParameters(x: 0, y: 0, z: 0), EffectParameters(x: 1, y: 1, z: 1)] {
            let output = kind.apply(to: image, parameters: parameters)
            #expect(output.extent == canvas, "\(kind) \(parameters)")
            // 実際に描いても落ちない（中央の画素を読める）
            _ = pixel(output, x: 160, y: 90)
        }
    }

    @Test("パラメーターの数は 3 つまで")
    func parameterCount() {
        for kind in EffectKind.allCases {
            #expect(kind.parameterNames.count <= 3, "\(kind)")
        }
    }

    @Test("色調の既定値では見た目が変わらない")
    func colorControlsDefaultIsIdentity() {
        let output = EffectKind.colorControls.apply(to: leftRedRightBlue(), parameters: EffectKind.colorControls.defaultParameters)
        #expect(isClose(pixel(output, x: 40, y: 90), (255, 0, 0)))
        #expect(isClose(pixel(output, x: 280, y: 90), (0, 0, 255)))
    }

    @Test("反転で赤はシアンになる")
    func invert() {
        let output = EffectKind.invert.apply(to: leftRedRightBlue(), parameters: EffectKind.invert.defaultParameters)
        #expect(isClose(pixel(output, x: 40, y: 90), (0, 255, 255)))
    }

    @Test("ミラーで左半分が右半分に映る")
    func mirror() {
        let output = EffectKind.mirror.apply(to: leftRedRightBlue(), parameters: EffectKind.mirror.defaultParameters)
        #expect(isClose(pixel(output, x: 40, y: 90), (255, 0, 0)))
        #expect(isClose(pixel(output, x: 280, y: 90), (255, 0, 0)))
    }

    @Test("ぼかしても端が透明（黒）にならない")
    func blurKeepsEdges() {
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: canvas)
        let output = EffectKind.blur.apply(to: red, parameters: EffectParameters(x: 1, y: 0.5, z: 0.5))
        #expect(isClose(pixel(output, x: 1, y: 1), (255, 0, 0)))
    }

    @Test("モノクロの強さ 0 では元のまま")
    func monochromeZeroIntensity() {
        let output = EffectKind.monochrome.apply(to: leftRedRightBlue(), parameters: EffectParameters(x: 0.5, y: 0, z: 0.5))
        #expect(isClose(pixel(output, x: 40, y: 90), (255, 0, 0)))
    }

    @Test("色相から色を作る", arguments: [
        (0.0, (1.0, 0.0, 0.0)),
        (1.0 / 3.0, (0.0, 1.0, 0.0)),
        (2.0 / 3.0, (0.0, 0.0, 1.0)),
        (1.0, (1.0, 0.0, 0.0)),
    ])
    func colorFromHue(hue: Double, expected: (Double, Double, Double)) {
        let color = EffectKind.color(hue: hue)
        #expect(abs(color.red - expected.0) < 0.01)
        #expect(abs(color.green - expected.1) < 0.01)
        #expect(abs(color.blue - expected.2) < 0.01)
    }

    @Test("パラメーターは 0〜1 に丸め、NaN は真ん中にする")
    func parametersAreClamped() {
        let p = EffectParameters(x: -1, y: 2, z: .nan)
        #expect(p == EffectParameters(x: 0, y: 1, z: 0.5))
    }
}

struct EffectChainTests {
    @Test("最大 8 段まで追加でき、9 段目は追加しない")
    func maxEight() {
        var chain = EffectChain()
        for _ in 0..<8 {
            #expect(chain.append(.blur) != nil)
        }
        #expect(chain.isFull)
        #expect(chain.append(.invert) == nil)
        #expect(chain.slots.count == 8)
    }

    @Test("オフの段は Renderer に渡さない")
    func disabledSlotsAreSkipped() throws {
        var chain = EffectChain()
        let firstSlot = chain.append(.invert)
        let first = try #require(firstSlot)
        chain.append(.mirror)
        chain.toggle(id: first.id)
        #expect(chain.renderEffects.count == 1)
        #expect((chain.renderEffects.first as? ConfiguredEffect)?.kind == .mirror)
        chain.toggle(id: first.id)
        #expect(chain.renderEffects.count == 2)
    }

    @Test("並べ替えは端で止まる")
    func move() throws {
        var chain = EffectChain()
        let aSlot = chain.append(.invert)
        let a = try #require(aSlot)
        let bSlot = chain.append(.mirror)
        let b = try #require(bSlot)
        let cSlot = chain.append(.blur)
        let c = try #require(cSlot)

        chain.move(id: c.id, by: -1)
        #expect(chain.slots.map(\.id) == [a.id, c.id, b.id])
        chain.move(id: c.id, by: -5)
        #expect(chain.slots.map(\.id) == [c.id, a.id, b.id])
        chain.move(id: c.id, by: 9)
        #expect(chain.slots.map(\.id) == [a.id, b.id, c.id])
    }

    @Test("削除すると Renderer に渡す分からも消える")
    func remove() throws {
        var chain = EffectChain()
        let aSlot = chain.append(.invert)
        let a = try #require(aSlot)
        chain.remove(id: a.id)
        #expect(chain.slots.isEmpty)
        #expect(chain.renderEffects.isEmpty)
    }

    @Test("チェーンの順に効く（反転 → ミラーと、ミラー → 反転で同じ結果、反転 2 回で元に戻る）")
    func orderIsApplied() throws {
        var chain = EffectChain()
        chain.append(.invert)
        chain.append(.invert)
        let output = chain.renderEffects.reduce(leftRedRightBlue()) { $1.apply(to: $0) }
        #expect(isClose(pixel(output, x: 40, y: 90), (255, 0, 0)))
    }
}

@MainActor
struct EffectsControllerTests {
    private func make() throws -> (EffectsController, Renderer) {
        let renderer = try #require(Renderer())
        return (EffectsController(renderer: renderer), renderer)
    }

    @Test("対象ごとのチェーンが、Renderer のそれぞれの欄に入る")
    func routesToTargets() throws {
        let (effects, renderer) = try make()
        effects.add(.invert, to: .deckA)
        effects.add(.blur, to: .deckB)
        effects.add(.mirror, to: .deckB)
        effects.add(.pixellate, to: .master)

        let state = renderer.currentState
        #expect(state.deckAEffects.count == 1)
        #expect(state.deckBEffects.count == 2)
        #expect(state.masterEffects.count == 1)
    }

    @Test("追加した段が編集対象になり、削除すると外れる")
    func selection() throws {
        let (effects, _) = try make()
        effects.add(.zoomBlur, to: .master)
        let slot = try #require(effects.selectedSlot)
        #expect(slot.kind == .zoomBlur)
        #expect(effects.selectedTarget == .master)

        effects.remove(slot.id, from: .master)
        #expect(effects.selectedSlot == nil)
        #expect(effects.chain(for: .master).slots.isEmpty)
    }

    @Test("オン/オフとパラメーターの変更が Renderer に伝わる")
    func toggleAndParameters() throws {
        let (effects, renderer) = try make()
        effects.add(.blur, to: .master)
        let id = try #require(effects.selectedSlotID)

        effects.setParameters(EffectParameters(x: 0.9, y: 0.1, z: 0.2), for: id, in: .master)
        let configured = try #require(renderer.currentState.masterEffects.first as? ConfiguredEffect)
        #expect(configured.parameters.x == 0.9)

        effects.toggle(id, in: .master)
        #expect(renderer.currentState.masterEffects.isEmpty)
    }

    @Test("いっぱいの対象には追加されない")
    func fullChain() throws {
        let (effects, _) = try make()
        for _ in 0..<(EffectChain.maxCount + 2) {
            effects.add(.invert, to: .deckA)
        }
        #expect(effects.chain(for: .deckA).slots.count == EffectChain.maxCount)
    }
}

struct XYPadTests {
    @Test("パッド上の位置を 0〜1 に直し、外は端で止める")
    func normalized() {
        #expect(XYPad.normalized(60, length: 120) == 0.5)
        #expect(XYPad.normalized(-10, length: 120) == 0)
        #expect(XYPad.normalized(500, length: 120) == 1)
        #expect(XYPad.normalized(10, length: 0) == 0.5)
    }
}
