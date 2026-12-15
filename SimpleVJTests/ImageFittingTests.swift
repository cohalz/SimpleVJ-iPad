import CoreImage
import Testing
@testable import SimpleVJ

struct ImageFittingTests {
    private let canvas = CGSize(width: 1280, height: 720)

    @Test("処理解像度は 720p と 1080p")
    func processingResolutionSizes() {
        #expect(ProcessingResolution.hd720.size == CGSize(width: 1280, height: 720))
        #expect(ProcessingResolution.hd1080.size == CGSize(width: 1920, height: 1080))
    }

    @Test("どんな大きさ・位置の素材でも、結果は処理解像度の枠ちょうどになる", arguments: [
        CGRect(x: 0, y: 0, width: 3840, height: 2160),     // 4K（縮小）
        CGRect(x: 0, y: 0, width: 1080, height: 1920),     // 縦長の動画
        CGRect(x: 0, y: 0, width: 320, height: 240),       // 小さい素材（拡大）
        CGRect(x: 500, y: -300, width: 1920, height: 1080), // 原点がずれている
    ])
    func extentMatchesCanvas(source: CGRect) {
        let image = CIImage(color: .red).cropped(to: source)
        for mode in [ScaleMode.fit, .fill] {
            let result = ImageFitting.fitted(image, into: canvas, mode: mode)
            #expect(result.extent == CGRect(origin: .zero, size: canvas))
        }
    }

    @Test("fill は枠を埋め、はみ出した部分を切り落とす")
    func fillCoversCanvas() {
        // 縦長の赤い素材を横長の枠に fill すると、端まで赤になる
        let image = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 1080, height: 1920))
        let result = ImageFitting.fitted(image, into: canvas, mode: .fill)
        #expect(isClose(pixel(result, x: 1, y: 360), (255, 0, 0)))
        #expect(isClose(pixel(result, x: 1278, y: 360), (255, 0, 0)))
    }

    @Test("fit は全体を収め、余白を黒で埋める")
    func fitLetterboxes() {
        // 縦長の赤い素材を横長の枠に fit すると、左右の端は黒、中央は赤になる
        let image = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 1080, height: 1920))
        let result = ImageFitting.fitted(image, into: canvas, mode: .fit)
        #expect(isClose(pixel(result, x: 1, y: 360), (0, 0, 0)))
        #expect(isClose(pixel(result, x: 640, y: 360), (255, 0, 0)))
    }
}
