import CoreImage
import Foundation
import Metal
import Testing
@testable import SimpleVJ

/// ジェネレーターの描画の重さを測る。実機（iPad）で動かして数字を見るためのもの。
/// 機種で値が変わるので、極端に遅い（1 フレーム 100 ms 超）ときだけ失敗にする。
@Suite(.serialized)
struct GeneratorPerformanceTests {
    /// 合成して GPU で描き終わるまでの、1 フレームあたりの平均と最大（ミリ秒）
    private func measure(_ state: PipelineState, frames: Int = 90) throws -> (average: Double, worst: Double) {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let queue = try #require(device.makeCommandQueue())
        let context = CIContext(mtlCommandQueue: queue, options: [.cacheIntermediates: false])
        let size = state.resolution.size
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width), height: Int(size.height), mipmapped: false)
        descriptor.usage = [.shaderWrite, .renderTarget]
        let texture = try #require(device.makeTexture(descriptor: descriptor))

        var times: [Double] = []
        for i in 0..<(frames + 10) {
            let time = Double(i) / 60
            var frameState = state
            frameState.currentBeat = time * 2 // 120 BPM
            let start = CFAbsoluteTimeGetCurrent()
            let image = Compositor.compose(frameState, time: time)
            let buffer = try #require(queue.makeCommandBuffer())
            let destination = CIRenderDestination(mtlTexture: texture, commandBuffer: buffer)
            _ = try context.startTask(toRender: image, from: CGRect(origin: .zero, size: size), to: destination, at: .zero)
            buffer.commit()
            buffer.waitUntilCompleted()
            // 最初の 10 フレームはシェーダーの準備で遅いので数えない
            if i >= 10 { times.append((CFAbsoluteTimeGetCurrent() - start) * 1000) }
        }
        return (times.reduce(0, +) / Double(times.count), times.max() ?? 0)
    }

    private func source(_ pattern: GeneratorPattern, resolution: ProcessingResolution, transparent: Bool = false) -> GeneratorSource {
        GeneratorSource.open(pattern.defaultSpec, maxLongSide: resolution.size.width, transparent: transparent)
    }

    @Test("図柄ごとの重さ（デッキ A だけ）", arguments: GeneratorPattern.allCases)
    func eachPattern(pattern: GeneratorPattern) throws {
        var state = PipelineState()
        state.resolution = .hd720
        state.deckA = source(pattern, resolution: .hd720)
        let result = try measure(state, frames: 60)
        print(String(format: "[計測] 720p %@: 平均 %.2f ms / 最大 %.2f ms", pattern.displayName, result.average, result.worst))
        #expect(result.worst < 100)
    }

    @Test("いちばん重い組み合わせ（A・B を半分ずつ混ぜ、オーバーレイにも重ねる）", arguments: ProcessingResolution.allCases)
    func heaviest(resolution: ProcessingResolution) throws {
        var state = PipelineState()
        state.resolution = resolution
        state.deckA = source(.starfield, resolution: resolution)
        state.deckB = source(.tunnel, resolution: resolution)
        state.crossfade = 0.5
        state.overlay = source(.laser, resolution: resolution, transparent: true)
        let result = try measure(state)
        print(String(format: "[計測] %@ スターフィールド＋トンネル＋レーザー: 平均 %.2f ms / 最大 %.2f ms", resolution.rawValue, result.average, result.worst))
        #expect(result.worst < 100)
    }
}
