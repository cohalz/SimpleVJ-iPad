import CoreImage
import Foundation
import Testing
@testable import SimpleVJ

struct GeneratorTests {
    private let size = CGSize(width: 320, height: 180)

    /// 画像全体を 8 × 4 の点で読み、まとめて返す（絵が変わったかを比べるため）
    private func samples(_ image: CIImage) -> [UInt8] {
        var values: [UInt8] = []
        for y in stride(from: 10.0, to: 180, by: 45) {
            for x in stride(from: 10.0, to: 320, by: 40) {
                values += pixel(image, x: x, y: y)
            }
        }
        return values
    }

    @Test("どの図柄も、処理解像度の大きさの絵を返す", arguments: GeneratorPattern.allCases)
    func extent(pattern: GeneratorPattern) {
        for transparent in [false, true] {
            let image = GeneratorRenderer.image(pattern.defaultSpec, size: size, time: 2.3, beat: 4.6, transparent: transparent)
            #expect(image.extent == CGRect(origin: .zero, size: size), "\(pattern) transparent=\(transparent)")
            _ = pixel(image, x: 160, y: 90)
        }
    }

    @Test("同じ時刻と拍なら、同じ絵になる", arguments: GeneratorPattern.allCases)
    func deterministic(pattern: GeneratorPattern) {
        let a = GeneratorRenderer.image(pattern.defaultSpec, size: size, time: 3.7, beat: 7.4)
        let b = GeneratorRenderer.image(pattern.defaultSpec, size: size, time: 3.7, beat: 7.4)
        #expect(samples(a) == samples(b))
    }

    @Test("時刻が進むと絵が変わる（ストロボ以外。ストロボは拍か点滅の周期で変わる）", arguments: GeneratorPattern.allCases.filter { $0 != .strobe })
    func animates(pattern: GeneratorPattern) {
        var spec = pattern.defaultSpec
        spec.beatSync = false
        let a = GeneratorRenderer.image(spec, size: size, time: 1.0, beat: nil)
        let b = GeneratorRenderer.image(spec, size: size, time: 1.37, beat: nil)
        #expect(samples(a) != samples(b), "\(pattern)")
    }

    @Test("ストロボ: 拍の頭は光り、拍の終わりは黒")
    func strobeOnBeat() {
        let spec = GeneratorPattern.strobe.defaultSpec
        let onBeat = GeneratorRenderer.image(spec, size: size, time: 0, beat: 8.0)
        let late = GeneratorRenderer.image(spec, size: size, time: 0, beat: 8.95)
        #expect(pixel(onBeat, x: 160, y: 90)[0] > 240)
        #expect(pixel(late, x: 160, y: 90)[0] < 20)
    }

    @Test("ストロボ: 拍がないときは時刻で点滅する")
    func strobeWithoutBeat() {
        var spec = GeneratorPattern.strobe.defaultSpec
        spec.speed = 0 // 1 秒に 1 回、最初の 0.25 秒だけ光る
        #expect(pixel(GeneratorRenderer.image(spec, size: size, time: 3.1, beat: nil), x: 160, y: 90)[0] > 240)
        #expect(pixel(GeneratorRenderer.image(spec, size: size, time: 3.6, beat: nil), x: 160, y: 90)[0] < 20)
    }

    @Test("拍に合わせると、拍の頭の前後で絵が変わる。オフなら拍は関係ない", arguments: [GeneratorPattern.tunnel, .checker, .starfield, .laser])
    func beatSync(pattern: GeneratorPattern) {
        var spec = pattern.defaultSpec
        spec.beatSync = true
        let before = GeneratorRenderer.image(spec, size: size, time: 2, beat: 3.98)
        let after = GeneratorRenderer.image(spec, size: size, time: 2, beat: 4.05)
        #expect(samples(before) != samples(after), "\(pattern)")

        spec.beatSync = false
        let offBefore = GeneratorRenderer.image(spec, size: size, time: 2, beat: 3.98)
        let offAfter = GeneratorRenderer.image(spec, size: size, time: 2, beat: 4.05)
        #expect(samples(offBefore) == samples(offAfter), "\(pattern)")
    }

    @Test("拍ごとに 1 ずつ進み、拍の頭で素早く進む")
    func beatStep() {
        #expect(GeneratorRenderer.beatStep(3) == 3)
        #expect(abs(GeneratorRenderer.beatStep(3.999) - 4) < 0.01)
        #expect(GeneratorRenderer.beatStep(3.25) > 3.7, "拍の 1/4 で 7 割以上進んでいる")
    }

    @Test("背景が黒い図柄はオーバーレイで黒が透明になり、それ以外は不透明のまま")
    func transparentBackground() {
        let strobe = GeneratorPattern.strobe.defaultSpec
        let dark = GeneratorRenderer.image(strobe, size: size, time: 0, beat: 8.95, transparent: true)
        #expect(pixel(dark, x: 160, y: 90)[3] < 10, "光っていないストロボは透明")
        let lit = GeneratorRenderer.image(strobe, size: size, time: 0, beat: 8.0, transparent: true)
        #expect(pixel(lit, x: 160, y: 90)[3] > 240, "光ったストロボは不透明")
        #expect(pixel(lit, x: 160, y: 90)[0] > 240, "色は暗くならない")

        let checker = GeneratorRenderer.image(GeneratorPattern.checker.defaultSpec, size: size, time: 1, beat: nil, transparent: true)
        #expect(pixel(checker, x: 160, y: 90)[3] == 255)
    }

    @Test("黒を透明にしても、光の色はそのまま")
    func blackToClearKeepsColor() {
        let rect = CGRect(x: 0, y: 0, width: 10, height: 10)
        let half = CIImage(color: CIColor(red: 0.5, green: 0.25, blue: 0)).cropped(to: rect)
        let output = GeneratorRenderer.blackToClear(half)
        // 黒い背景に重ねると元の色に戻る
        let composited = output.composited(over: CIImage(color: .black).cropped(to: rect))
        let original = pixel(half, x: 5, y: 5)
        let back = pixel(composited, x: 5, y: 5)
        #expect(isClose(back, (Int(original[0]), Int(original[1]), Int(original[2]))))
    }

    @Test("虹は時間とともに色が変わり、決まった色は変わらない")
    func colors() {
        #expect(GeneratorColor.rainbow.ciColor(time: 0) != GeneratorColor.rainbow.ciColor(time: 3))
        #expect(GeneratorColor.red.ciColor(time: 0) == GeneratorColor.red.ciColor(time: 3))
    }

    @Test("速さは 0〜1 に収める")
    func speedClamp() {
        var spec = GeneratorPattern.gradient.defaultSpec
        spec.speed = 3
        #expect(spec.speed == 1)
        spec.speed = -1
        #expect(spec.speed == 0)
    }

    @Test("デッキでは拍を受け取って描く")
    @MainActor
    func source() async throws {
        let item = MediaItem(id: UUID(), kind: .generator, fileName: "", addedAt: .now, generator: GeneratorPattern.strobe.defaultSpec)
        let source = try await DeckController.openSource(item, url: URL(filePath: "/dev/null"), maxLongSide: 1280)
        let lit = try #require(source.frame(at: 0, beat: 8.0))
        let dark = try #require(source.frame(at: 0, beat: 8.95))
        #expect(lit.extent.size == CGSize(width: 1280, height: 720))
        #expect(pixel(lit, x: 640, y: 360)[0] > 240)
        #expect(pixel(dark, x: 640, y: 360)[0] < 20)
    }

    @Test("拍を使わない素材は、拍を渡しても時刻だけのフレームを返す")
    func defaultFrameIgnoresBeat() {
        let source = SolidSource(color: CIColor(red: 1, green: 0, blue: 0))
        #expect(source.frame(at: 1, beat: 3)?.extent == source.frame(at: 1)?.extent)
    }
}

@MainActor
struct GeneratorLibraryTests {
    @Test("初回だけ 8 種類を入れ、消しても次の起動では戻さない")
    func defaultsOnce() throws {
        let temp = try TemporaryDirectory()
        let store = LibraryStore(directories: temp.libraryDirectories)
        #expect(store.addDefaultGeneratorsIfNeeded())
        #expect(store.items.compactMap(\.generator?.pattern) == GeneratorPattern.allCases)

        for item in store.items { store.delete(item) }
        let reopened = LibraryStore(directories: temp.libraryDirectories)
        #expect(!reopened.addDefaultGeneratorsIfNeeded())
        #expect(reopened.items.isEmpty)
    }

    @Test("ロゴを入れ済みでも、ジェネレーターは別に 1 回だけ入る")
    func independentOfLogo() throws {
        let temp = try TemporaryDirectory()
        let store = LibraryStore(directories: temp.libraryDirectories)
        store.addDefaultLogoIfNeeded()
        #expect(store.addDefaultGeneratorsIfNeeded())
        #expect(store.items.count == 9)
    }

    @Test("設定は保存され、起動し直しても残る")
    func persists() throws {
        let temp = try TemporaryDirectory()
        let store = LibraryStore(directories: temp.libraryDirectories)
        let item = store.addGenerator(GeneratorPattern.laser.defaultSpec)
        var spec = GeneratorPattern.laser.defaultSpec
        spec.primary = .rainbow
        spec.speed = 0.9
        spec.beatSync = false
        #expect(store.updateGenerator(item.id, spec: spec)?.generator == spec)

        let reopened = LibraryStore(directories: temp.libraryDirectories)
        #expect(reopened.items.first?.generator == spec)
    }
}
