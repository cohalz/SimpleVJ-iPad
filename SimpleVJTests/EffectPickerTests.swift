import CoreGraphics
import CoreImage
import Testing
@testable import SimpleVJ

struct EffectCatalogTests {
    @Test("一覧には、すべてのエフェクトがちょうど 1 回ずつ並ぶ")
    func coversAllKindsOnce() {
        let listed = EffectCatalog.categories.flatMap(\.kinds)
        #expect(listed.count == EffectKind.allCases.count)
        #expect(Set(listed) == Set(EffectKind.allCases))
    }
}

struct EffectPreviewerTests {
    private let red = SolidSource(color: CIColor(red: 1, green: 0, blue: 0), size: CGSize(width: 640, height: 360))
    private let blue = SolidSource(color: CIColor(red: 0, green: 0, blue: 1), size: CGSize(width: 640, height: 360))

    /// CGImage の中央の画素（RGBA）
    private func centerPixel(_ image: CGImage) -> [UInt8] {
        let ci = CIImage(cgImage: image)
        return pixel(ci, x: ci.extent.midX, y: ci.extent.midY)
    }

    @Test("すべてのエフェクトのサムネイルを、320x180 で作る")
    func allThumbnails() {
        let base = EffectPreviewer.colorBars(size: CGSize(width: 1280, height: 720))
        let thumbnails = EffectPreviewer.thumbnails(base: base)
        #expect(Set(thumbnails.keys) == Set(EffectKind.allCases))
        for (kind, image) in thumbnails {
            #expect(image.width == 320, "\(kind)")
            #expect(image.height == 180, "\(kind)")
        }
    }

    @Test("デッキを選んでいるときは、そのデッキのコマにかける")
    func deckSource() throws {
        var state = PipelineState()
        state.deckA = red
        state.deckB = blue
        let baseA = EffectPreviewer.baseImage(from: state, target: .deckA, hostTime: 0)
        let baseB = EffectPreviewer.baseImage(from: state, target: .deckB, hostTime: 0)

        // 反転のサムネイル: 赤 → シアン、青 → 黄
        let invertA = try #require(EffectPreviewer.thumbnails(base: baseA, kinds: [.invert])[.invert])
        let invertB = try #require(EffectPreviewer.thumbnails(base: baseB, kinds: [.invert])[.invert])
        let a = centerPixel(invertA)
        let b = centerPixel(invertB)
        #expect(a[0] < 60 && a[1] > 200 && a[2] > 200, "A の反転はシアン: \(a)")
        #expect(b[0] > 200 && b[1] > 200 && b[2] < 60, "B の反転は黄: \(b)")
    }

    @Test("マスターを選んでいるときは、クロスフェーダーの位置で混ぜたコマにかける")
    func masterSource() {
        var state = PipelineState()
        state.deckA = red
        state.deckB = blue
        state.crossfade = 1
        let base = EffectPreviewer.baseImage(from: state, target: .master, hostTime: 0)
        let center = pixel(base, x: 640, y: 360)
        #expect(center[2] > 200 && center[0] < 60, "B だけが映っている: \(center)")
    }

    @Test("マスターのサムネイルには、デッキのエフェクトもかかったコマを使う")
    func masterIncludesDeckEffects() {
        var state = PipelineState()
        state.deckA = red
        state.deckAEffects = [ConfiguredEffect(kind: .invert, parameters: EffectKind.invert.defaultParameters)]
        let base = EffectPreviewer.baseImage(from: state, target: .master, hostTime: 0)
        let center = pixel(base, x: 640, y: 360)
        #expect(center[0] < 60 && center[1] > 200, "デッキ A の反転がかかってシアン: \(center)")
    }

    @Test("デッキが空なら、色の帯の見本にする（真っ黒にならない）", arguments: EffectTarget.allCases)
    func emptyDeckUsesColorBars(target: EffectTarget) {
        let base = EffectPreviewer.baseImage(from: PipelineState(), target: target, hostTime: 0)
        #expect(base.extent == CGRect(x: 0, y: 0, width: 1280, height: 720))
        // 上の帯の左端は白
        let topLeft = pixel(base, x: 20, y: 700)
        #expect(topLeft[0] > 200 && topLeft[1] > 200 && topLeft[2] > 200, "\(topLeft)")
    }

    @Test("フレームをまだ出せない素材（読み込み中の動画など）も見本にする")
    func pendingSourceUsesColorBars() {
        var state = PipelineState()
        state.deckA = EmptySource()
        let base = EffectPreviewer.baseImage(from: state, target: .deckA, hostTime: 0)
        let topLeft = pixel(base, x: 20, y: 700)
        #expect(topLeft[0] > 200, "\(topLeft)")
    }
}

struct OverlayPreviewTests {
    /// 真ん中に白い四角があり、まわりが透明な素材
    private struct SquareOverlay: FrameSource {
        func frame(at time: TimeInterval) -> CIImage? {
            CIImage(color: CIColor(red: 1, green: 1, blue: 1))
                .cropped(to: CGRect(x: 540, y: 260, width: 200, height: 200))
                .composited(over: CIImage.clear.cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720)))
        }
    }

    @Test("オーバーレイのサムネイルは、透明な部分を残したままエフェクトをかけてから黒に重ねる")
    func overlayInvertKeepsBlackBackground() throws {
        var state = PipelineState()
        state.overlays[0].source = SquareOverlay()
        let base = EffectPreviewer.baseImage(from: state, target: .overlay1, hostTime: 0)
        #expect(pixel(base, x: 5, y: 5)[3] == 0, "元のコマは透明なまま")

        let invert = try #require(EffectPreviewer.thumbnails(base: base, kinds: [.invert])[.invert])
        let ci = CIImage(cgImage: invert)
        #expect(isClose(pixel(ci, x: 160, y: 90), (0, 0, 0)), "白い四角は反転して黒")
        #expect(isClose(pixel(ci, x: 5, y: 5), (0, 0, 0)), "まわりは白くならず黒のまま")
    }
}

@MainActor
struct EffectPickerFlowTests {
    @Test("サムネイルの元の状態は、Renderer のいまの状態")
    func previewSourceState() throws {
        let renderer = try #require(Renderer())
        let effects = EffectsController(renderer: renderer)
        renderer.updateState { $0.crossfade = 0.7 }
        #expect(effects.previewSourceState().crossfade == 0.7)
        #expect(EffectsController(renderer: nil).previewSourceState().crossfade == 0)
    }
}
