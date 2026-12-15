import Testing
@testable import SimpleVJ

@MainActor
struct MixControllerTests {
    private func make() throws -> (MixController, Renderer) {
        let renderer = try #require(Renderer())
        return (MixController(renderer: renderer), renderer)
    }

    @Test("初期状態は A だけ・明るさ 100%・ブラックアウトなし")
    func initialState() throws {
        let (mix, renderer) = try make()
        #expect(mix.crossfade == 0)
        #expect(mix.masterBrightness == 1)
        #expect(!mix.isBlackout)
        #expect(renderer.currentState.crossfade == 0)
        #expect(renderer.currentState.masterBrightness == 1)
    }

    @Test("クロスフェーダーの位置は Renderer に伝わり、範囲外は丸める")
    func crossfade() throws {
        let (mix, renderer) = try make()
        mix.crossfade = 0.3
        #expect(renderer.currentState.crossfade == 0.3)
        mix.crossfade = 1.7
        #expect(mix.crossfade == 1)
        #expect(renderer.currentState.crossfade == 1)
        mix.crossfade = -1
        #expect(mix.crossfade == 0)
        mix.crossfade = .nan
        #expect(mix.crossfade == 0)
    }

    @Test("カットは近い方の反対側に一発で切り替える", arguments: [
        (0.0, 1.0), (0.3, 1.0), (0.5, 0.0), (0.7, 0.0), (1.0, 0.0),
    ])
    func cut(from: Double, to: Double) throws {
        let (mix, renderer) = try make()
        mix.crossfade = from
        mix.cut()
        #expect(mix.crossfade == to)
        #expect(renderer.currentState.crossfade == to)
    }

    @Test("カットを 2 回押すと元に戻る")
    func cutTwice() throws {
        let (mix, _) = try make()
        mix.cut()
        mix.cut()
        #expect(mix.crossfade == 0)
    }

    @Test("マスターの明るさは Renderer に伝わり、範囲外は丸める")
    func brightness() throws {
        let (mix, renderer) = try make()
        mix.masterBrightness = 0.4
        #expect(renderer.currentState.masterBrightness == 0.4)
        mix.masterBrightness = 3
        #expect(mix.masterBrightness == 1)
    }

    @Test("ブラックアウト中は真っ黒にし、解除すると元の明るさに戻る")
    func blackout() throws {
        let (mix, renderer) = try make()
        mix.masterBrightness = 0.6

        mix.toggleBlackout()
        #expect(mix.isBlackout)
        #expect(renderer.currentState.masterBrightness == 0)

        // ブラックアウト中に明るさを動かしても、黒のまま
        mix.masterBrightness = 0.8
        #expect(renderer.currentState.masterBrightness == 0)

        mix.toggleBlackout()
        #expect(renderer.currentState.masterBrightness == 0.8)
    }

    @Test("Renderer がなくても落ちない")
    func withoutRenderer() {
        let mix = MixController(renderer: nil)
        mix.crossfade = 0.5
        mix.cut()
        mix.toggleBlackout()
        #expect(mix.effectiveBrightness == 0)
    }
}

struct CrossfadeDragTests {
    @Test("プレビューの幅いっぱいのドラッグで A から B まで動く")
    func fullWidth() {
        #expect(MixController.crossfade(from: 0, dragWidth: 800, previewWidth: 800) == 1)
        #expect(MixController.crossfade(from: 1, dragWidth: -800, previewWidth: 800) == 0)
    }

    @Test("ドラッグした量に比例して動き、端で止まる")
    func proportional() {
        #expect(MixController.crossfade(from: 0.5, dragWidth: 200, previewWidth: 800) == 0.75)
        #expect(MixController.crossfade(from: 0.9, dragWidth: 400, previewWidth: 800) == 1)
        #expect(MixController.crossfade(from: 0.1, dragWidth: -400, previewWidth: 800) == 0)
    }

    @Test("幅が 0 のときは動かさない")
    func zeroWidth() {
        #expect(MixController.crossfade(from: 0.4, dragWidth: 100, previewWidth: 0) == 0.4)
    }
}
