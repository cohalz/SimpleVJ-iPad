import CoreGraphics
import QuartzCore
import Testing
@testable import SimpleVJ

@MainActor
struct ExternalDisplayControllerTests {
    private func make() throws -> (ExternalDisplayController, Renderer) {
        let renderer = try #require(Renderer())
        return (ExternalDisplayController(renderer: renderer), renderer)
    }

    @Test("つなぐと表示先が Renderer に登録され、解像度が分かる")
    func connect() throws {
        let (external, renderer) = try make()
        let target = OutputTarget(layer: CAMetalLayer())

        external.connect(target: target, resolution: CGSize(width: 1920, height: 1080))

        #expect(external.isConnected)
        #expect(external.resolution == CGSize(width: 1920, height: 1080))
        #expect(renderer.outputCount == 1)
    }

    @Test("切ると表示先が Renderer から外れ、描画もしなくなる")
    func disconnect() throws {
        let (external, renderer) = try make()
        let target = OutputTarget(layer: CAMetalLayer())
        target.isVisible = true
        external.connect(target: target, resolution: CGSize(width: 1920, height: 1080))

        external.disconnect()

        #expect(!external.isConnected)
        #expect(external.resolution == nil)
        #expect(renderer.outputCount == 0)
        #expect(!target.isVisible)
    }

    @Test("つながっていないときに切っても落ちない")
    func disconnectWithoutConnection() throws {
        let (external, renderer) = try make()
        external.disconnect()
        external.disconnect()
        #expect(!external.isConnected)
        #expect(renderer.outputCount == 0)
    }

    @Test("抜き差しを何度くり返しても、表示先は 1 つだけ")
    func repeatedReconnect() throws {
        let (external, renderer) = try make()
        // アプリでは表示先をビューが持つので、テストでも全部持っておく
        var targets: [OutputTarget] = []
        for _ in 0..<20 {
            let target = OutputTarget(layer: CAMetalLayer())
            targets.append(target)
            external.connect(target: target, resolution: CGSize(width: 1280, height: 720))
        }
        #expect(renderer.outputCount == 1)
        #expect(external.currentTarget === targets.last)
        for _ in 0..<20 {
            let target = OutputTarget(layer: CAMetalLayer())
            external.connect(target: target, resolution: CGSize(width: 1280, height: 720))
            external.disconnect()
        }
        #expect(renderer.outputCount == 0)
    }

    @Test("Fit/Fill の設定は、接続中の表示先と次につなぐ表示先の両方にかかる")
    func scaleMode() throws {
        let (external, _) = try make()
        let first = OutputTarget(layer: CAMetalLayer())
        external.connect(target: first, resolution: CGSize(width: 1920, height: 1080))
        #expect(first.scaleMode == .fit)

        external.scaleMode = .fill
        #expect(first.scaleMode == .fill)

        external.disconnect()
        let second = OutputTarget(layer: CAMetalLayer())
        external.connect(target: second, resolution: CGSize(width: 1920, height: 1080))
        #expect(second.scaleMode == .fill)
    }

    @Test("表示先がなくなっても（ビューが消えても）Renderer の登録は自動で外れる")
    func targetDeallocated() throws {
        let (external, renderer) = try make()
        do {
            let target = OutputTarget(layer: CAMetalLayer())
            external.connect(target: target, resolution: CGSize(width: 1920, height: 1080))
            #expect(renderer.outputCount == 1)
        }
        #expect(renderer.outputCount == 0)
        #expect(external.currentTarget == nil)
    }
}
