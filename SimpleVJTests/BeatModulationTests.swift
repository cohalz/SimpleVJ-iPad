import CoreImage
import Foundation
import Testing
@testable import SimpleVJ

struct BeatModulationTests {
    private func wave(_ shape: BeatModulation.Shape, beats: Double = 1, at beat: Double) -> Double {
        BeatModulation(target: .x, shape: shape, beats: beats).wave(beat: beat)
    }

    @Test("跳ねて戻る: 拍の頭でいちばん強く、拍の途中では弱い")
    func pulse() {
        #expect(abs(wave(.pulse, at: 3.0) - 1) < 1e-9)
        #expect(wave(.pulse, at: 3.5) < 0.06)
        #expect(wave(.pulse, at: 3.1) > wave(.pulse, at: 3.3))
    }

    @Test("往復: 頭で 0、半分で 1、次の頭で 0 に戻る")
    func triangle() {
        #expect(abs(wave(.triangle, at: 2.0)) < 1e-9)
        #expect(abs(wave(.triangle, at: 2.5) - 1) < 1e-9)
        #expect(abs(wave(.triangle, at: 2.999)) < 1e-3)
    }

    @Test("切り替え: 1 回ごとに強い・弱いが入れ替わる")
    func toggle() {
        #expect(wave(.toggle, at: 0.2) == 1)
        #expect(wave(.toggle, at: 1.2) == 0)
        #expect(wave(.toggle, at: 2.9) == 1)
    }

    @Test("一段ずつ: 4 段階で上がり、5 回目に最初の段へ戻る")
    func steps() {
        let values = (0..<6).map { wave(.steps, at: Double($0) + 0.5) }
        #expect(values.map { ($0 * 3).rounded() } == [0, 1, 2, 3, 0, 1])
    }

    @Test("ばらばら: 1 回の中では同じ値で、同じ拍なら毎回同じ。0〜1 に収まる")
    func random() {
        #expect(wave(.random, at: 5.1) == wave(.random, at: 5.9))
        #expect(wave(.random, at: 5.1) == BeatModulation(target: .x, shape: .random).wave(beat: 5.1))
        let values = (0..<32).map { wave(.random, at: Double($0)) }
        #expect(values.allSatisfy { (0...1).contains($0) })
        #expect(Set(values.map { ($0 * 10).rounded() }).count > 4, "回ごとに違う値になる")
    }

    @Test("長さで 1 回分の長さが変わる", arguments: BeatModulation.lengthChoices)
    func length(beats: Double) {
        // 1 回分の頭はいつも 1、半分では弱い
        #expect(abs(wave(.pulse, beats: beats, at: beats * 3) - 1) < 1e-9)
        #expect(wave(.pulse, beats: beats, at: beats * 3.5) < 0.06)
    }

    @Test("長さは選べる値にそろえる")
    func lengthClamp() {
        #expect(BeatModulation(target: .x, beats: 3).beats == 2 || BeatModulation(target: .x, beats: 3).beats == 4)
        #expect(BeatModulation(target: .x, beats: 0.3).beats == 0.25)
        #expect(BeatModulation(target: .x, beats: -1).beats == 1)
        #expect(BeatModulation(target: .x, depth: 5).depth == 1)
    }

    @Test("深さの分だけパラメーターを上げ、1 を超えない。選んだものだけを動かす")
    func modulated() {
        let p = EffectParameters(x: 0.2, y: 0.3, z: 0.9)
        let beat = BeatModulation(target: .x, shape: .toggle, depth: 0.5)
        #expect(beat.modulated(p, beat: 0.1) == EffectParameters(x: 0.7, y: 0.3, z: 0.9), "強いとき 20% → 70%")
        #expect(beat.modulated(p, beat: 1.1) == p, "弱いときはスライダーの値")
        let z = BeatModulation(target: .z, shape: .toggle, depth: 0.5)
        #expect(z.modulated(p, beat: 0.1).z == 1, "1 で止める")
    }

    @Test("オン / オフ: 切り替え・1 拍なら、拍ごとにかかる・かからないが入れ替わる")
    func onOff() {
        let beat = BeatModulation(target: .onOff, shape: .toggle, beats: 1)
        #expect(beat.isApplied(beat: 0.5))
        #expect(!beat.isApplied(beat: 1.5))
        #expect(beat.isApplied(beat: 2.5))
        #expect(BeatModulation(target: .x, shape: .toggle).isApplied(beat: 1.5), "パラメーターを動かすときは常にかける")
    }

    @Test("段に付けた設定で、反転が拍ごとにかかったり外れたりする。BPM の時計がないときは動かさない")
    func configuredEffect() {
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 18))
        let effect = ConfiguredEffect(kind: .invert, parameters: EffectKind.invert.defaultParameters, beat: BeatModulation(target: .onOff, shape: .toggle))
        #expect(pixel(effect.apply(to: white, context: EffectContext(beat: 0.5)), x: 5, y: 5)[0] < 10, "かかって黒")
        #expect(pixel(effect.apply(to: white, context: EffectContext(beat: 1.5)), x: 5, y: 5)[0] > 245, "外れて白")
        #expect(pixel(effect.apply(to: white, context: EffectContext(beat: nil)), x: 5, y: 5)[0] < 10, "時計がなければ、いつもどおりかける")
    }

    @Test("段に付けた設定で、明るさが拍の頭で上がる")
    func modulatesBrightness() {
        let gray = CIImage(color: CIColor(red: 0.3, green: 0.3, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 18))
        let effect = ConfiguredEffect(kind: .colorControls, parameters: EffectKind.colorControls.defaultParameters, beat: BeatModulation(target: .x, shape: .pulse, depth: 0.5))
        let head = pixel(effect.apply(to: gray, context: EffectContext(beat: 4.0)), x: 5, y: 5)[0]
        let middle = pixel(effect.apply(to: gray, context: EffectContext(beat: 4.6)), x: 5, y: 5)[0]
        #expect(head > middle + 30, "head \(head) middle \(middle)")
    }
}

struct BeatModulationSettingsTests {
    @Test("BPM の 4 種類以外は、最初の「動かすもの」がそのエフェクトにあるパラメーターかオン / オフ", arguments: EffectKind.allCases)
    func initialTarget(kind: EffectKind) {
        let initial = BeatModulation.initial(for: kind)
        #expect(kind.beatTargets.contains(initial.target))
        if kind.parameterNames.isEmpty {
            #expect(initial.target == .onOff)
            #expect(initial.shape == .toggle)
        }
    }

    @Test("拍で動かせるのは 26 種類（BPM の 4 種類を除く）")
    func count() {
        #expect(EffectKind.allCases.filter { !$0.isBeatDriven }.count == 26)
    }

    @Test("万華鏡は一段ずつ、ほかは跳ねて戻るから始める")
    func initialShape() {
        #expect(BeatModulation.initial(for: .kaleidoscope).shape == .steps)
        #expect(BeatModulation.initial(for: .blur).shape == .pulse)
        #expect(BeatModulation.initial(for: .blur).target == .x)
    }

    @Test("段に設定を付けて外せる。BPM のエフェクトには付けない")
    func chainSetBeat() {
        var chain = EffectChain()
        let blur = chain.append(.blur)!
        let bump = chain.append(.bpmBump)!
        chain.setBeat(.initial(for: .blur), id: blur.id)
        chain.setBeat(BeatModulation(target: .x), id: bump.id)
        #expect(chain.slots[0].beat == .initial(for: .blur))
        #expect(chain.slots[1].beat == nil)
        #expect((chain.renderEffects.first as? ConfiguredEffect)?.beat == .initial(for: .blur))
        chain.setBeat(nil, id: blur.id)
        #expect(chain.slots[0].beat == nil)
    }

    @Test("古い段の設定（拍の項目なし）も読め、保存して読み直せる")
    func codable() throws {
        let old = #"{"id":"7C2A9F0E-1B2C-4D3E-8F90-123456789ABC","kind":"blur","parameters":{"x":0.2,"y":0.5,"z":0.5},"isEnabled":true}"#
        let slot = try JSONDecoder().decode(EffectSlot.self, from: Data(old.utf8))
        #expect(slot.beat == nil)
        var withBeat = slot
        withBeat.beat = BeatModulation(target: .x, shape: .steps, beats: 2, depth: 0.8)
        let decoded = try JSONDecoder().decode(EffectSlot.self, from: JSONEncoder().encode(withBeat))
        #expect(decoded == withBeat)
    }
}
