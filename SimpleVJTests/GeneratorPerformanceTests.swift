import CoreImage
import Foundation
import Metal
import os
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
        for i in 0..<(frames + 30) {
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
            // 最初の 30 フレームはシェーダーの準備で遅いので数えない
            if i >= 30 { times.append((CFAbsoluteTimeGetCurrent() - start) * 1000) }
        }
        return (times.reduce(0, +) / Double(times.count), times.max() ?? 0)
    }

    /// 極端に遅くないか。シミュレーターの GPU は実機と違うので、実機でだけ確かめる
    private func expectFast(_ result: (average: Double, worst: Double)) {
        #if !targetEnvironment(simulator)
        #expect(result.worst < 100)
        #endif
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
        expectFast(result)
    }

    @Test("いちばん重いシーン（4 層・図形 40 個・光を足す重ね方）", arguments: ProcessingResolution.allCases)
    func heaviestScene(resolution: ProcessingResolution) throws {
        let layer = SceneLayer(shape: .star, arrangement: .scatter, count: 10, size: 0.3, color: .rainbow, opacity: 0.9, additive: true,
                               rotation: 0.5, flow: .up, flowSpeed: 0.4, breathe: 0.5, beatBounce: true, beatFlash: true)
        let spec = SceneSpec(name: "重い", background: .gradient, backgroundColor: .black, backgroundColor2: .pink, layers: Array(repeating: layer, count: 4))
        var state = PipelineState()
        state.resolution = resolution
        state.deckA = SceneSource.open(spec, maxLongSide: resolution.size.width)
        let result = try measure(state)
        print(String(format: "[計測] %@ シーン 40 個: 平均 %.2f ms / 最大 %.2f ms", resolution.rawValue, result.average, result.worst))
        expectFast(result)
    }

    @Test("立体の見本の重さ（デッキ A だけ）", arguments: ShaderPresets.all)
    func shaderPreset(spec: ShaderSpec) async throws {
        for resolution in [ProcessingResolution.hd1080, .hd720] {
            var state = PipelineState()
            state.resolution = resolution
            state.deckA = try await ShaderSource.open(spec, maxLongSide: resolution.size.width)
            let result = try measure(state, frames: 60)
            print(String(format: "[計測] %@ %@: 平均 %.2f ms / 最大 %.2f ms", resolution.rawValue, spec.name, result.average, result.worst))
            expectFast(result)
        }
    }

    @Test("いちばん重い組み合わせ（A・B を半分ずつ混ぜ、オーバーレイにも重ねる）", arguments: ProcessingResolution.allCases)
    func heaviest(resolution: ProcessingResolution) throws {
        var state = PipelineState()
        state.resolution = resolution
        state.deckA = source(.starfield, resolution: resolution)
        state.deckB = source(.tunnel, resolution: resolution)
        state.crossfade = 0.5
        state.overlays[0].source = source(.laser, resolution: resolution, transparent: true)
        let result = try measure(state)
        print(String(format: "[計測] %@ スターフィールド＋トンネル＋レーザー: 平均 %.2f ms / 最大 %.2f ms", resolution.rawValue, result.average, result.worst))
        expectFast(result)
    }

    @Test("音の波形の重さ（A・B を混ぜ、レイヤー 1 に波形を重ねる）", arguments: WaveformStyle.allCases)
    func waveform(style: WaveformStyle) throws {
        let input = AudioInput(capture: SilentCapture())
        input.receive(SyntheticAudio.samples(at: 1.2), sampleRate: 48000)
        for resolution in [ProcessingResolution.hd1080, .hd720] {
            var state = PipelineState()
            state.resolution = resolution
            state.deckA = source(.starfield, resolution: resolution)
            state.deckB = source(.tunnel, resolution: resolution)
            state.crossfade = 0.5
            state.overlays[0].source = try WaveformSource.open(
                WaveformSpec(style: style, color: .rainbow), maxLongSide: resolution.size.width, transparent: true, inputWithoutPermissionCheck: input
            )
            let result = try measure(state, frames: 60)
            print(String(format: "[計測] %@ 波形 %@: 平均 %.2f ms / 最大 %.2f ms", resolution.rawValue, style.displayName, result.average, result.worst))
            expectFast(result)
        }
    }

    @Test("拍のエフェクトの重さ（A・B を混ぜ、マスターにかける）", arguments: [EffectKind.quake, .tremor, .slide, .splitter, .stretch, .rotationZoom, .blur])
    func beatEffect(kind: EffectKind) throws {
        var state = PipelineState()
        state.resolution = .hd1080
        state.deckA = source(.starfield, resolution: .hd1080)
        state.deckB = source(.tunnel, resolution: .hd1080)
        state.crossfade = 0.5
        // ぼかしは「拍で動かす」をオンにした段として測る
        let beat: BeatModulation? = kind == .blur ? BeatModulation(target: .x, shape: .pulse, depth: 0.6) : nil
        state.masterEffects = [ConfiguredEffect(kind: kind, parameters: kind.defaultParameters, beat: beat)]
        let result = try measure(state, frames: 60)
        print(String(format: "[計測] hd1080 %@%@: 平均 %.2f ms / 最大 %.2f ms", kind.displayName, beat == nil ? "" : "（拍で動かす）", result.average, result.worst))
        expectFast(result)
    }

    @Test("レイヤー 3 枚を使う組み合わせ（A・B を混ぜ、ロゴ・名札＋ロゴバウンス・レーザー＋エフェクトを重ねる）", arguments: ProcessingResolution.allCases)
    func threeLayers(resolution: ProcessingResolution) async throws {
        let width = resolution.size.width
        var state = PipelineState()
        state.resolution = resolution
        state.deckA = source(.starfield, resolution: resolution)
        state.deckB = source(.tunnel, resolution: resolution)
        state.crossfade = 0.5
        var logo = LogoSpec()
        logo.position = .bottomLeading
        logo.sizeRatio = 0.2
        state.overlays[0].source = try await LogoSource.open(logo, maxLongSide: width, transparent: true)
        state.overlays[1].source = try await NameTagSource.open(NameTagSpec(name: "DJ NAME"), iconURL: nil, maxLongSide: width, transparent: true)
        state.overlays[1].effects = [
            ConfiguredEffect(kind: .logoBounce, parameters: EffectKind.logoBounce.defaultParameters),
            ConfiguredEffect(kind: .bpmBump, parameters: EffectKind.bpmBump.defaultParameters),
        ]
        state.overlays[2].source = source(.laser, resolution: resolution, transparent: true)
        state.overlays[2].effects = [
            ConfiguredEffect(kind: .bloom, parameters: EffectKind.bloom.defaultParameters),
            ConfiguredEffect(kind: .rgbSplit, parameters: EffectKind.rgbSplit.defaultParameters),
        ]
        let result = try measure(state)
        print(String(format: "[計測] %@ レイヤー 3 枚: 平均 %.2f ms / 最大 %.2f ms", resolution.rawValue, result.average, result.worst))
        expectFast(result)
    }
}

/// マイクを使わない偽物（重さを測るときは、決まった音を入れて描く）
private final class SilentCapture: AudioCapturing, @unchecked Sendable {
    func start(onSamples: @escaping @Sendable ([Float], Double) -> Void) throws {}
    func stop() {}
}
