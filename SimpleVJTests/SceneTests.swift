import CoreImage
import Foundation
import Testing
@testable import SimpleVJ

/// テスト用のシーンを作る
func makeLayer(
    _ shape: SceneShape = .circle, _ arrangement: SceneArrangement = .center, count: Int = 5,
    color: GeneratorColor = .white, rotation: Double = 0.3, flow: SceneFlow = .none, flowSpeed: Double = 0,
    breathe: Double = 0, beatBounce: Bool = false, beatFlash: Bool = false
) -> SceneLayer {
    SceneLayer(shape: shape, arrangement: arrangement, count: count, size: 0.4, color: color, opacity: 1, additive: false,
               rotation: rotation, flow: flow, flowSpeed: flowSpeed, breathe: breathe, beatBounce: beatBounce, beatFlash: beatFlash)
}

struct SceneTests {
    private let size = CGSize(width: 320, height: 180)

    private func samples(_ image: CIImage) -> [UInt8] {
        var values: [UInt8] = []
        for y in stride(from: 10.0, to: 180, by: 30) {
            for x in stride(from: 10.0, to: 320, by: 30) {
                values += pixel(image, x: x, y: y)
            }
        }
        return values
    }

    @Test("どの図形・並べ方でも、処理解像度の大きさの絵を返す", arguments: SceneShape.allCases)
    func everyShape(shape: SceneShape) {
        for arrangement in SceneArrangement.allCases {
            var spec = SceneSpec.sample
            spec.layers = [makeLayer(shape, arrangement, count: 7, flow: .left, flowSpeed: 0.5, breathe: 0.5, beatBounce: true, beatFlash: true)]
            let image = SceneRenderer.image(spec.normalized(), size: size, time: 2.3, beat: 4.6)
            #expect(image.extent == CGRect(origin: .zero, size: size), "\(shape) \(arrangement)")
            _ = pixel(image, x: 160, y: 90)
        }
    }

    @Test("図形の画像は 8 種類とも描けている")
    func sprites() {
        #expect(SceneRenderer.sprites.count == SceneShape.allCases.count)
    }

    @Test("同じ時刻と拍なら同じ絵、時刻が進むと変わる")
    func deterministic() {
        let spec = SceneSpec.sample
        let a = SceneRenderer.image(spec, size: size, time: 3.1, beat: 6.2)
        let b = SceneRenderer.image(spec, size: size, time: 3.1, beat: 6.2)
        let later = SceneRenderer.image(spec, size: size, time: 3.6, beat: 6.2)
        #expect(samples(a) == samples(b))
        #expect(samples(a) != samples(later))
    }

    @Test("拍で弾む層は、拍の頭の前後で絵が変わる。拍に合わせない層は変わらない")
    func beat() {
        var spec = SceneSpec.sample
        spec.background = .solid
        // 弾む前後の大きさの違いが、調べる点にかかるよう大きめにする
        var bouncing = makeLayer(.square, .center, count: 1, rotation: 0, beatBounce: true)
        bouncing.size = 0.8
        spec.layers = [bouncing]
        let before = SceneRenderer.image(spec, size: size, time: 2, beat: 3.98)
        let after = SceneRenderer.image(spec, size: size, time: 2, beat: 4.02)
        #expect(samples(before) != samples(after))

        spec.layers = [makeLayer(.square, .center, count: 1, rotation: 0)]
        #expect(samples(SceneRenderer.image(spec, size: size, time: 2, beat: 3.98)) == samples(SceneRenderer.image(spec, size: size, time: 2, beat: 4.02)))
    }

    @Test("背景が「なし」なら、図形の外は透明。単色なら不透明")
    func transparentBackground() {
        var spec = SceneSpec.sample
        spec.background = .none
        spec.layers = [makeLayer(.circle, .center, count: 1, rotation: 0)]
        let clear = SceneRenderer.image(spec, size: size, time: 0, beat: nil)
        #expect(pixel(clear, x: 5, y: 5)[3] == 0, "角は透明")
        #expect(pixel(clear, x: 160, y: 90)[3] > 240, "中央の円は不透明")

        spec.background = .solid
        spec.backgroundColor = .red
        let solid = SceneRenderer.image(spec, size: size, time: 0, beat: nil)
        #expect(isClose(pixel(solid, x: 5, y: 5), (255, 38, 38), tolerance: 6))
    }

    @Test("図形は指定の色で描く")
    func color() {
        var spec = SceneSpec.sample
        spec.background = .solid
        spec.backgroundColor = .black
        spec.layers = [makeLayer(.square, .center, count: 1, color: .cyan, rotation: 0)]
        let image = SceneRenderer.image(spec, size: size, time: 0, beat: nil)
        let center = pixel(image, x: 160, y: 90)
        #expect(center[0] < 80 && center[1] > 200 && center[2] > 230, "\(center)")
    }

    @Test("流れて画面の外に出た図形は、反対側から戻る")
    func wrap() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 50)
        #expect(SceneRenderer.wrap(CGPoint(x: 115, y: 10), in: rect, margin: 10).x == -5)
        #expect(SceneRenderer.wrap(CGPoint(x: -15, y: 10), in: rect, margin: 10).x == 105)
        #expect(SceneRenderer.wrap(CGPoint(x: 50, y: 25), in: rect, margin: 10) == CGPoint(x: 50, y: 25))
    }

    @Test("並べ方ごとに、図形の数だけ位置を返す")
    func positions() {
        let rect = CGRect(x: 0, y: 0, width: 1280, height: 720)
        for arrangement in SceneArrangement.allCases {
            let layer = makeLayer(.dot, arrangement, count: 13)
            let positions = SceneRenderer.basePositions(layer, index: 0, rect: rect, time: 1)
            #expect(positions.count == 13, "\(arrangement)")
            #expect(positions.allSatisfy { rect.insetBy(dx: -1, dy: -1).contains($0) }, "\(arrangement)")
        }
    }

    @Test("範囲の外は収め、層は 4 枚まで、図形は合計 40 個まで。どの層にも 1 個は残る")
    func normalized() {
        var spec = SceneSpec.sample
        spec.name = "   "
        var wild = makeLayer(count: 99)
        wild.size = 5
        wild.opacity = -1
        wild.rotation = .nan
        spec.layers = Array(repeating: wild, count: 6)
        let result = spec.normalized()
        #expect(result.name == "シーン")
        #expect(result.layers.count == 4)
        #expect(result.layers.reduce(0) { $0 + $1.count } <= SceneSpec.maxTotalCount)
        #expect(result.layers.allSatisfy { $0.count >= 1 && $0.count <= 30 })
        #expect(result.layers[0].size == 1)
        #expect(result.layers[0].opacity == 0.1)
        #expect(result.layers[0].rotation == 0)

        spec.layers = []
        #expect(!spec.normalized().layers.isEmpty, "層がなければ見本の層を使う")
    }

    @Test("デッキでは拍を受け取って描き、背景なしでも枠の大きさは変わらない")
    @MainActor
    func source() async throws {
        var spec = SceneSpec.sample
        spec.background = .none
        let item = MediaItem(id: UUID(), kind: .scene, fileName: "", addedAt: .now, scene: spec)
        let source = try await DeckController.openSource(item, url: URL(filePath: "/dev/null"), maxLongSide: 1280)
        let frame = try #require(source.frame(at: 1, beat: 2))
        #expect(frame.extent.size == CGSize(width: 1280, height: 720))
    }
}

@MainActor
struct SceneLibraryTests {
    @Test("シーンは収めた値で保存され、起動し直しても残る")
    func persists() throws {
        let temp = try TemporaryDirectory()
        let store = LibraryStore(directories: temp.libraryDirectories)
        var spec = SceneSpec.sample
        spec.layers[0].count = 500
        let item = store.addScene(spec)
        #expect(item.scene == spec.normalized())

        let reopened = LibraryStore(directories: temp.libraryDirectories)
        #expect(reopened.items.first?.scene == spec.normalized())
    }
}
