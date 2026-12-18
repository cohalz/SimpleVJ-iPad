import CoreImage
import Foundation
import Testing
@testable import SimpleVJ

struct NewBeatEffectTests {
    static let kinds: [EffectKind] = [.quake, .tremor, .slide, .splitter, .stretch, .rotationZoom]
    private let extent = CGRect(x: 0, y: 0, width: 160, height: 90)

    /// 左半分が赤・右半分が青、真ん中に白い四角がある絵（動きが分かるように）
    private var source: CIImage {
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 80, height: 90))
        let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(x: 80, y: 0, width: 80, height: 90))
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 60, y: 30, width: 40, height: 30))
        return white.composited(over: red.composited(over: blue))
    }

    /// 絵全体の画素（1 回で読む）
    private func pixels(_ image: CIImage) -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: 160 * 90 * 4)
        rawContext.render(image, toBitmap: &buffer, rowBytes: 160 * 4, bounds: extent, format: .RGBA8, colorSpace: nil)
        return buffer
    }

    /// 2 つの絵で、はっきり違う画素の数
    private func differentPixels(_ a: [UInt8], _ b: [UInt8]) -> Int {
        stride(from: 0, to: a.count, by: 4).filter { i in (0..<3).contains { abs(Int(a[i + $0]) - Int(b[i + $0])) > 40 } }.count
    }

    private func apply(_ kind: EffectKind, beat: Double?) -> CIImage {
        kind.apply(to: source, parameters: kind.defaultParameters, context: EffectContext(beat: beat))
    }

    @Test("拍の頭のあたりでは元の絵と違い、同じ拍なら同じ絵、範囲は変わらない", arguments: kinds)
    func changesOnBeat(kind: EffectKind) {
        // 分割は 2 拍目（2×2）、スライドは動いている途中、それ以外は拍の頭のすぐあと
        let beat = switch kind {
        case .splitter: 1.05
        case .slide: 4.2
        default: 4.03
        }
        let moved = apply(kind, beat: beat)
        #expect(moved.extent == extent)
        #expect(differentPixels(pixels(moved), pixels(source)) > 40, "元の絵と違う")
        #expect(pixels(apply(kind, beat: beat)) == pixels(moved), "同じ拍なら同じ絵")
    }

    @Test("BPM の時計がないときは何もしない", arguments: kinds)
    func noClock(kind: EffectKind) {
        #expect(pixels(apply(kind, beat: nil)) == pixels(source))
    }

    @Test("揺れ・伸び縮み・回転ズームは、拍の終わりには元に戻っている", arguments: [EffectKind.quake, .stretch, .rotationZoom])
    func returns(kind: EffectKind) {
        let different = differentPixels(pixels(apply(kind, beat: 4.97)), pixels(source))
        #expect(different < 160 * 90 / 20, "拍の終わりに違う画素: \(different)")
    }

    @Test("分割: 拍ごとに 1 → 2 → 3 枚並びになり、1 に戻る")
    func splitCount() {
        #expect((0..<7).map { EffectKind.splitCount(beat: Double($0) + 0.5, length: 1, finest: 3) } == [1, 2, 3, 1, 2, 3, 1])
        #expect(EffectKind.splitCount(beat: 2.5, length: 2, finest: 4) == 2)
        // 2×2 のとき、左下の 1 枚の右側（もとの絵の右半分）が青
        let split = apply(.splitter, beat: 1.5)
        #expect(isClose(pixel(split, x: 60, y: 10), (0, 0, 255)))
        #expect(isClose(pixel(split, x: 100, y: 10), (255, 0, 0)), "右下の 1 枚の左側は赤")
    }

    @Test("スライド: はみ出した分が反対側から出てきて、空いた所ができない")
    func slideWraps() {
        // 1 拍目の終わりには 1/4（40 px）右へずれている
        let slid = apply(.slide, beat: 1.95)
        #expect(isClose(pixel(slid, x: 20, y: 10), (0, 0, 255)), "左端には、右からはみ出した青")
        #expect(isClose(pixel(slid, x: 100, y: 10), (255, 0, 0)), "40 px 右へずれた赤")
        let all = pixels(slid)
        #expect(stride(from: 3, to: all.count, by: 4).allSatisfy { all[$0] == 255 }, "透明な所がない")
    }

    @Test("震え: 向き（横 / 縦 / 円）で、ずれる向きが変わる")
    func tremorDirection() {
        // 1 拍に 4 回、量を最大にして、横と縦でずれ方を比べる
        let horizontal = EffectKind.tremor.apply(to: source, parameters: EffectParameters(x: 1, y: 0, z: 0), context: EffectContext(beat: 0.0625))
        let vertical = EffectKind.tremor.apply(to: source, parameters: EffectParameters(x: 1, y: 0.5, z: 0), context: EffectContext(beat: 0.0625))
        // 横に震えると右へ約 2.7 px ずれるので、白い四角の左端（x = 60）のすぐ内側は赤になる。縦では白のまま
        #expect(isClose(pixel(horizontal, x: 61, y: 45), (255, 0, 0)))
        #expect(isClose(pixel(vertical, x: 61, y: 45), (255, 255, 255)))
    }

    @Test("オーバーレイ（まわりが透明）にかけても、透明な所は透明のまま")
    func transparentStaysClear() {
        let square = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 60, y: 30, width: 40, height: 30))
            .composited(over: CIImage.clear.cropped(to: extent))
        for kind in Self.kinds {
            let output = kind.apply(to: square, parameters: kind.defaultParameters, context: EffectContext(beat: 4.03))
            #expect(pixel(output, x: 3, y: 3)[3] == 0, "\(kind)")
        }
    }

    @Test("選択画面の「拍」の欄に 6 種類が並び、「拍で動かす」の設定は出さない")
    func catalog() {
        let beatKinds = EffectCatalog.categories.first { $0.name == "拍" }?.kinds ?? []
        #expect(Self.kinds.allSatisfy { beatKinds.contains($0) })
        #expect(Self.kinds.allSatisfy { $0.isBeatDriven })
        #expect(Self.kinds.allSatisfy { !$0.preservesLayout })
    }
}
