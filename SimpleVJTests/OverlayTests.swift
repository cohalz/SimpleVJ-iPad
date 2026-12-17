import CoreImage
import Foundation
import Testing
@testable import SimpleVJ

/// 真ん中に白い四角があり、まわりが透明な素材（文字のオーバーレイの代わり）
private struct WhiteSquareOverlay: FrameSource {
    func frame(at time: TimeInterval) -> CIImage? {
        CIImage(color: CIColor(red: 1, green: 1, blue: 1))
            .cropped(to: CGRect(x: 540, y: 260, width: 200, height: 200))
            .composited(over: CIImage.clear.cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720)))
    }
}

/// 左下の角が (x, y) にある 100×100 の白い四角。まわりは透明
private struct SquareAt: FrameSource {
    let x: CGFloat
    let y: CGFloat
    func frame(at time: TimeInterval) -> CIImage? {
        CIImage(color: CIColor(red: 1, green: 1, blue: 1))
            .cropped(to: CGRect(x: x, y: y, width: 100, height: 100))
            .composited(over: CIImage.clear.cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720)))
    }
}

struct OverlayCompositorTests {
    private let red = SolidSource(color: CIColor(red: 1, green: 0, blue: 0))

    private func state() -> PipelineState {
        var state = PipelineState()
        state.deckA = red
        state.overlays[0].source = WhiteSquareOverlay()
        return state
    }

    @Test("オーバーレイは A/B を混ぜた映像の上に乗り、透明な部分は下の映像が見える")
    func overlaysOnTop() {
        let output = Compositor.compose(state(), time: 0)
        #expect(isClose(pixel(output, x: 640, y: 360), (255, 255, 255)), "真ん中は白い四角")
        #expect(isClose(pixel(output, x: 50, y: 50), (255, 0, 0)), "まわりは下のデッキの赤")
    }

    @Test("非表示や不透明度 0 のときは重ねない")
    func hidden() {
        var hidden = state()
        hidden.overlays[0].visible = false
        #expect(isClose(pixel(Compositor.compose(hidden, time: 0), x: 640, y: 360), (255, 0, 0)))

        var transparent = state()
        transparent.overlays[0].opacity = 0
        #expect(isClose(pixel(Compositor.compose(transparent, time: 0), x: 640, y: 360), (255, 0, 0)))
    }

    @Test("不透明度 50% なら、下の映像と半々に混ざる")
    func halfOpacity() {
        var half = state()
        half.overlays[0].opacity = 0.5
        let center = pixel(Compositor.compose(half, time: 0), x: 640, y: 360)
        #expect(isClose(center, (255, 128, 128), tolerance: 4), "\(center)")
    }

    @Test("レイヤーは 1 → 2 → 3 の順に重なり、後のレイヤーが上に来る")
    func layerOrder() {
        var state = PipelineState()
        state.deckA = red
        state.overlays[0].source = SolidSource(color: CIColor(red: 0, green: 1, blue: 0))
        state.overlays[1].source = WhiteSquareOverlay()
        let output = Compositor.compose(state, time: 0)
        #expect(isClose(pixel(output, x: 640, y: 360), (255, 255, 255)), "真ん中はレイヤー 2 の白")
        #expect(isClose(pixel(output, x: 50, y: 50), (0, 255, 0)), "まわりはレイヤー 1 の緑")

        state.overlays[2].source = SolidSource(color: CIColor(red: 0, green: 0, blue: 1))
        #expect(isClose(pixel(Compositor.compose(state, time: 0), x: 640, y: 360), (0, 0, 255)), "レイヤー 3 がいちばん上")
        state.overlays[2].visible = false
        #expect(isClose(pixel(Compositor.compose(state, time: 0), x: 640, y: 360), (255, 255, 255)), "隠したレイヤーは描かない")
    }

    @Test("レイヤーのエフェクトは、そのレイヤーだけにかかる")
    func layerEffectsAreSeparate() {
        var state = PipelineState()
        state.deckA = red
        state.overlays[0].source = WhiteSquareOverlay()
        state.overlays[1].source = SquareAt(x: 100, y: 100)
        state.overlays[1].effects = [ConfiguredEffect(kind: .invert, parameters: EffectKind.invert.defaultParameters)]
        let output = Compositor.compose(state, time: 0)
        #expect(isClose(pixel(output, x: 640, y: 360), (255, 255, 255)), "レイヤー 1 の白は反転しない")
        #expect(isClose(pixel(output, x: 150, y: 150), (0, 0, 0)), "レイヤー 2 の白だけが反転して黒")
        #expect(isClose(pixel(output, x: 1200, y: 650), (255, 0, 0)), "下の赤はそのまま")
    }

    @Test("オーバーレイのエフェクトはオーバーレイだけにかかり、下の映像には効かない")
    func overlayEffectsOnlyAffectOverlay() {
        var state = state()
        state.overlays[0].effects = [ReplaceColorEffect(color: CIColor(red: 0, green: 1, blue: 0))]
        // 透明な部分も含めて置き換えるエフェクトなので、オーバーレイ全体が緑になる
        let output = Compositor.compose(state, time: 0)
        #expect(isClose(pixel(output, x: 640, y: 360), (0, 255, 0)))

        var invert = self.state()
        invert.overlays[0].effects = [ConfiguredEffect(kind: .invert, parameters: EffectKind.invert.defaultParameters)]
        let inverted = Compositor.compose(invert, time: 0)
        #expect(isClose(pixel(inverted, x: 640, y: 360), (0, 0, 0)), "白い四角だけが反転して黒")
        #expect(isClose(pixel(inverted, x: 50, y: 50), (255, 0, 0)), "下の赤は反転しない（透明な部分が白くならない）")
    }

    @Test("マスターのエフェクトは、オーバーレイも含めた全体にかかる")
    func masterAppliesToOverlayToo() {
        var state = state()
        state.masterEffects = [ConfiguredEffect(kind: .invert, parameters: EffectKind.invert.defaultParameters)]
        let output = Compositor.compose(state, time: 0)
        #expect(isClose(pixel(output, x: 640, y: 360), (0, 0, 0)), "白い四角も反転")
        #expect(isClose(pixel(output, x: 50, y: 50), (0, 255, 255)), "赤も反転してシアン")
    }

    @Test("文字を透明な背景で描くと、文字のない所は透明になる")
    func transparentText() throws {
        let image = try #require(TextRenderer.ciImage(TextSpec(text: "VJ", sizeRatio: 0.3), size: CGSize(width: 1280, height: 720), transparent: true))
        let corner = pixel(image, x: 5, y: 5)
        #expect(corner[3] == 0, "四隅は透明: \(corner)")
    }

    @Test("文字の素材を透明な背景で開ける")
    func transparentTextSource() async throws {
        let source = try await TextSource.open(TextSpec(text: "VJ"), maxLongSide: 1280, transparent: true)
        let frame = try #require(source.frame(at: 0))
        #expect(pixel(frame, x: 5, y: 5)[3] == 0)
    }
}

struct BeatEffectTests {
    @Test("BPM バンプは拍の頭で大きく、拍の終わりに向かって元の大きさへ戻る")
    func bumpScale() {
        let start = EffectKind.bumpScale(beat: 4.0, amount: 1, speed: 0.5)
        let middle = EffectKind.bumpScale(beat: 4.5, amount: 1, speed: 0.5)
        let end = EffectKind.bumpScale(beat: 4.99, amount: 1, speed: 0.5)
        #expect(abs(start - 1.3) < 1e-9, "量 100% で 30% 大きくなる")
        #expect(middle < start)
        #expect(end < middle)
        #expect(end < 1.01)
        #expect(EffectKind.bumpScale(beat: 4.0, amount: 0, speed: 0.5) == 1, "量 0 なら大きさは変わらない")
    }

    @Test("BPM バンプは、真ん中を中心に大きくする（範囲は元のまま）")
    func bumpKeepsCenter() {
        let image = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720))
        let p = EffectParameters(x: 1, y: 0.5, z: 0.5)
        let output = EffectKind.bpmBump.apply(to: image, parameters: p, context: EffectContext(beat: 0))
        #expect(output.extent == image.extent)
    }

    @Test("拍の情報がないときは、BPM のエフェクトは何もしない")
    func noBeat() {
        let image = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180))
        for kind in [EffectKind.bpmBump, .bpmStrobe] {
            let output = kind.apply(to: image, parameters: kind.defaultParameters, context: .none)
            #expect(isClose(pixel(output, x: 160, y: 90), (255, 0, 0)), "\(kind)")
        }
    }

    @Test("BPM ストロボは X で 1 / 2 / 4 拍ごとを選ぶ", arguments: [(0.0, 1), (0.4, 2), (0.9, 4), (1.0, 4)])
    func strobeBeats(x: Double, expected: Int) {
        #expect(EffectKind.strobeBeats(x: x) == expected)
    }

    @Test("BPM ストロボは区切りの前半だけ表示する")
    func strobeVisibility() {
        // 1 拍ごと
        #expect(EffectKind.strobeVisible(beat: 3.0, x: 0))
        #expect(EffectKind.strobeVisible(beat: 3.4, x: 0))
        #expect(!EffectKind.strobeVisible(beat: 3.6, x: 0))
        // 2 拍ごと
        #expect(EffectKind.strobeVisible(beat: 4.9, x: 0.4))
        #expect(!EffectKind.strobeVisible(beat: 5.1, x: 0.4))
    }

    @Test("BPM ストロボで消えているときは透明になる（オーバーレイなら下の映像が見える）")
    func strobeHiddenIsTransparent() {
        var state = PipelineState()
        state.deckA = SolidSource(color: CIColor(red: 1, green: 0, blue: 0))
        state.overlays[0].source = WhiteSquareOverlay()
        state.overlays[0].effects = [ConfiguredEffect(kind: .bpmStrobe, parameters: EffectKind.bpmStrobe.defaultParameters)]

        state.currentBeat = 2.1
        #expect(isClose(pixel(Compositor.compose(state, time: 0), x: 640, y: 360), (255, 255, 255)), "表示中")
        state.currentBeat = 2.7
        #expect(isClose(pixel(Compositor.compose(state, time: 0), x: 640, y: 360), (255, 0, 0)), "消えて下の赤が見える")
    }

    @Test("選択画面に拍のエフェクトも並ぶ")
    func catalog() {
        let listed = EffectCatalog.categories.flatMap(\.kinds)
        #expect(listed.contains(.bpmBump))
        #expect(listed.contains(.bpmStrobe))
    }
}

@MainActor
struct TempoBeatClockTests {
    @Test("自動切り替えが Stop でも、拍の時計は Renderer に渡す")
    func beatClockAlwaysPushed() throws {
        let renderer = try #require(Renderer())
        let tempo = TempoController(renderer: renderer, mix: nil, now: { 50 })
        #expect(tempo.mode == .stop)
        #expect(renderer.currentState.beatClock?.bpm == 120)
        tempo.nudge(by: 10)
        #expect(renderer.currentState.beatClock?.bpm == 130)
    }
}

@MainActor
struct OverlayControllerTests {
    private func textItem(_ text: String) -> MediaItem {
        MediaItem(id: UUID(), kind: .text, fileName: "", addedAt: .now, text: TextSpec(text: text))
    }

    @Test("文字の素材を読み込むと、背景が透明なオーバーレイになる")
    func loadText() async throws {
        let renderer = try #require(Renderer())
        let overlay = OverlayController(renderer: renderer)
        let item = textItem("ON TOP")

        await overlay.load(item, url: URL(filePath: "/dev/null"))

        #expect(overlay.item == item)
        let frame = try #require(renderer.currentState.overlays[0].source?.frame(at: 0))
        #expect(pixel(frame, x: 5, y: 5)[3] == 0, "四隅は透明")
    }

    @Test("表示 / 非表示と不透明度が Renderer に伝わり、範囲外は丸める")
    func visibilityAndOpacity() throws {
        let renderer = try #require(Renderer())
        let overlay = OverlayController(renderer: renderer)
        overlay.isVisible = false
        #expect(renderer.currentState.overlays[0].visible == false)
        overlay.opacity = 0.3
        #expect(renderer.currentState.overlays[0].opacity == 0.3)
        overlay.opacity = 4
        #expect(overlay.opacity == 1)
    }

    @Test("動画を読み込んで取り出すと、動画は解放され、音は出さない")
    func videoEject() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try await MediaFixtures.makeVideo(in: temp.url)
        let renderer = try #require(Renderer())
        let overlay = OverlayController(renderer: renderer)
        let item = MediaItem(id: UUID(), kind: .video, fileName: url.lastPathComponent, addedAt: .now)

        await overlay.load(item, url: url)
        let video = try #require(overlay.videoSource)
        #expect(video.isMuted)

        overlay.eject()
        #expect(video.isReleased)
        #expect(overlay.item == nil)
        #expect(renderer.currentState.overlays[0].source == nil)
    }

    @Test("ライブラリから消す素材を使っていたら外し、直した文字は読み込み直す")
    func ejectAndReload() async throws {
        let renderer = try #require(Renderer())
        let overlay = OverlayController(renderer: renderer)
        var item = textItem("OLD")
        await overlay.load(item, url: URL(filePath: "/dev/null"))

        item.text = TextSpec(text: "NEW")
        await overlay.reload(using: item, url: URL(filePath: "/dev/null"))
        #expect(overlay.item?.text?.text == "NEW")

        overlay.ejectIfUsing(textItem("OTHER"))
        #expect(overlay.item != nil, "別の素材なら外さない")
        overlay.ejectIfUsing(item)
        #expect(overlay.item == nil)
    }

    @Test("エフェクトの対象「レイヤー N」のチェーンは、そのレイヤーの欄にだけ入る")
    func overlayEffectTarget() throws {
        let renderer = try #require(Renderer())
        let effects = EffectsController(renderer: renderer)
        effects.add(.bpmBump, to: .overlay2)
        #expect(renderer.currentState.overlays[1].effects.count == 1)
        #expect(renderer.currentState.overlays[0].effects.isEmpty)
        #expect(renderer.currentState.overlays[2].effects.isEmpty)
        #expect(renderer.currentState.masterEffects.isEmpty)
    }

    @Test("レイヤーの番号とエフェクトの対象が対応する")
    func effectTargetMapping() {
        #expect(EffectTarget.overlay(0) == .overlay1)
        #expect(EffectTarget.overlay(1) == .overlay2)
        #expect(EffectTarget.overlay(2) == .overlay3)
        #expect(EffectTarget.overlay3.overlayLayer == 2)
        #expect(EffectTarget.master.overlayLayer == nil)
        #expect(EffectTarget.allCases.map(\.displayName) == ["デッキ A", "デッキ B", "レイヤー 1", "レイヤー 2", "レイヤー 3", "マスター"])
    }

    @Test("レイヤーごとの操作は、そのレイヤーの欄にだけ伝わる")
    func layerControllerWritesOwnLayer() throws {
        let renderer = try #require(Renderer())
        let overlays = OverlayLayers(renderer: renderer)
        #expect(overlays.layers.count == 3)
        overlays.layer(2).isVisible = false
        overlays.layer(1).opacity = 0.4
        #expect(renderer.currentState.overlays.map(\.visible) == [true, true, false])
        #expect(renderer.currentState.overlays.map(\.opacity) == [1, 0.4, 1])
    }

    @Test("3 枚のレイヤーへ読み込み、消す素材・直した素材はすべてのレイヤーで扱う")
    func layersLoadEjectReload() async throws {
        let renderer = try #require(Renderer())
        let overlays = OverlayLayers(renderer: renderer)
        var name = textItem("DJ")
        let logo = textItem("LOGO")
        await overlays.load(name, url: URL(filePath: "/dev/null"), into: 1)
        await overlays.load(logo, url: URL(filePath: "/dev/null"), into: 0)
        await overlays.load(name, url: URL(filePath: "/dev/null"), into: 2)
        #expect(overlays.layers.map { $0.item?.text?.text } == ["LOGO", "DJ", "DJ"])
        #expect(renderer.currentState.overlays.allSatisfy { $0.source != nil })

        name.text = TextSpec(text: "DJ NEW")
        await overlays.reload(using: name, url: URL(filePath: "/dev/null"))
        #expect(overlays.layers.map { $0.item?.text?.text } == ["LOGO", "DJ NEW", "DJ NEW"])

        overlays.ejectIfUsing(name)
        #expect(overlays.layers.map { $0.item?.text?.text } == ["LOGO", nil, nil])
        #expect(renderer.currentState.overlays.map { $0.source == nil } == [false, true, true])
    }

    @Test("選んでいるレイヤーは 0〜2 に丸める")
    func selectedClamped() {
        let overlays = OverlayLayers(renderer: nil)
        overlays.selected = 5
        #expect(overlays.selected == 2)
        overlays.selected = -1
        #expect(overlays.selected == 0)
        #expect(overlays.layer(9) === overlays.layers[2])
    }
}
