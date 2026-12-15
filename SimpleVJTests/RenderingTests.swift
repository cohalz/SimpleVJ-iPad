import CoreImage
import Metal
import Testing
@testable import SimpleVJ

struct FrameGateTests {
    @Test("処理中のフレームが上限に達したら、次のフレームを飛ばして数える")
    func dropsWhenFull() {
        let gate = FrameGate(maxInFlight: 1)
        #expect(gate.tryEnter())
        #expect(!gate.tryEnter())
        #expect(!gate.tryEnter())
        #expect(gate.droppedFrames == 2)

        gate.leave()
        #expect(gate.inFlight == 0)
        #expect(gate.tryEnter())
        #expect(gate.droppedFrames == 2)
    }

    @Test("上限が 2 なら 2 フレームまで同時に処理できる")
    func allowsUpToLimit() {
        let gate = FrameGate(maxInFlight: 2)
        #expect(gate.tryEnter())
        #expect(gate.tryEnter())
        #expect(!gate.tryEnter())
    }

    @Test("leave を余計に呼んでも処理中の数は負にならない")
    func leaveIsSafe() {
        let gate = FrameGate()
        gate.leave()
        #expect(gate.inFlight == 0)
        #expect(gate.tryEnter())
    }
}

struct TextureIOTests {
    @Test("テクスチャに書いて読み戻しても、上下が入れ替わらない")
    func roundTripKeepsOrientation() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let queue = try #require(device.makeCommandQueue())
        let context = CIContext(mtlCommandQueue: queue)
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let texture = try #require(TextureIO.makeTexture(device: device, width: 320, height: 180))

        // 上半分が赤、下半分が青
        let top = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 90, width: 320, height: 90))
        let bottom = CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 90))
        let image = top.composited(over: bottom)

        let commandBuffer = try #require(queue.makeCommandBuffer())
        TextureIO.render(image, to: texture, context: context, commandBuffer: commandBuffer, colorSpace: colorSpace)
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        let readBack = TextureIO.image(from: texture, colorSpace: colorSpace)
        #expect(readBack.extent == CGRect(x: 0, y: 0, width: 320, height: 180))
        let upper = pixel(readBack, x: 160, y: 170, context: context)
        let lower = pixel(readBack, x: 160, y: 10, context: context)
        #expect(upper[0] > 200 && upper[2] < 50, "上は赤のはず: \(upper)")
        #expect(lower[2] > 200 && lower[0] < 50, "下は青のはず: \(lower)")
    }
}

struct RendererTests {
    @Test("状態の更新が写しに反映される")
    func updateState() throws {
        let renderer = try #require(Renderer())
        renderer.updateState { state in
            state.crossfade = 0.25
            state.resolution = .hd1080
        }
        #expect(renderer.currentState.crossfade == 0.25)
        #expect(renderer.currentState.resolution == .hd1080)
    }

    @Test("仮の素材は処理解像度より大きく、毎回フレームを返す")
    func testPatternSource() throws {
        let source = TestPatternSource(label: "A", color: CIColor(red: 1, green: 0, blue: 0))
        let frame = try #require(source.frame(at: 1.5))
        #expect(frame.extent.width >= ProcessingResolution.hd1080.size.width)
    }
}
