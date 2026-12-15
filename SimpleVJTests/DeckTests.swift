import AVFoundation
import CoreImage
import Testing
@testable import SimpleVJ

/// 条件が満たされるまで最大 `timeout` 秒待つ
@MainActor
func waitUntil(timeout: Double = 5, _ condition: @MainActor () -> Bool) async -> Bool {
    let deadline = Date.now.addingTimeInterval(timeout)
    while Date.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(50))
    }
    return condition()
}

struct VideoGeometryTests {
    @Test("4K は長い辺が上限まで縮小され、縦横比を保つ")
    func scalesDown4K() {
        let size = VideoSource.scaledSize(CGSize(width: 3840, height: 2160), maxLongSide: 1280)
        #expect(size == CGSize(width: 1280, height: 720))
    }

    @Test("上限より小さい動画は拡大しない")
    func doesNotUpscale() {
        let size = VideoSource.scaledSize(CGSize(width: 640, height: 360), maxLongSide: 1280)
        #expect(size == CGSize(width: 640, height: 360))
    }

    @Test("縦長の動画も長い辺で縮小する")
    func portrait() {
        let size = VideoSource.scaledSize(CGSize(width: 1080, height: 1920), maxLongSide: 1280)
        #expect(size == CGSize(width: 720, height: 1280))
    }

    @Test("preferredTransform から向きを求める", arguments: [
        (CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0), CGImagePropertyOrientation.up),
        (CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0), .right),
        (CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 1920), .left),
        (CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 1920, ty: 1080), .down),
    ])
    func orientation(transform: CGAffineTransform, expected: CGImagePropertyOrientation) {
        #expect(VideoSource.orientation(for: transform) == expected)
    }
}

@MainActor
struct VideoSourceTests {
    @Test("再生するとフレームを取り出せ、上限の大きさに縮小されている")
    func producesFrames() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try await MediaFixtures.makeVideo(in: temp.url, width: 1280, height: 720, frameCount: 60)

        let source = try await VideoSource.open(url: url, maxLongSide: 640)
        defer { source.release() }
        source.play()

        #expect(await waitUntil { source.frame(at: 0) != nil })
        let frame = try #require(source.frame(at: 0))
        #expect(frame.extent.width == 640)
        #expect(frame.extent.height == 360)
    }

    @Test("最後まで来ると先頭に戻ってループする")
    func loops() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        // 0.5 秒の動画
        let url = try await MediaFixtures.makeVideo(in: temp.url, frameCount: 15)

        let source = try await VideoSource.open(url: url, maxLongSide: 640)
        defer { source.release() }
        source.play()

        #expect(await waitUntil(timeout: 6) { source.loopCount >= 2 })
        #expect(source.isPlaying, "ループ後も再生が続いている")
    }

    @Test("再生速度は 0.25〜2.0 倍に丸め、再生中の速度に反映する")
    func speed() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try await MediaFixtures.makeVideo(in: temp.url)

        let source = try await VideoSource.open(url: url, maxLongSide: 640)
        defer { source.release() }
        source.play()
        #expect(await waitUntil { source.isPlaying })

        source.setSpeed(1.5)
        #expect(source.playerRate == 1.5)
        source.setSpeed(10)
        #expect(source.speed == 2.0)
        source.setSpeed(0)
        #expect(source.speed == 0.25)
    }

    @Test("解放すると再生が止まり、フレームを返さなくなる")
    func release() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try await MediaFixtures.makeVideo(in: temp.url)

        let source = try await VideoSource.open(url: url, maxLongSide: 640)
        source.play()
        #expect(await waitUntil { source.frame(at: 0) != nil })

        source.release()
        #expect(!source.isPlaying)
        #expect(source.frame(at: 0) == nil)
        // 解放後に play を呼んでも再生しない
        source.play()
        #expect(!source.isPlaying)
    }

    @Test("HDMI の抜き差しなどでシステムに止められたら、再生し直す")
    func resumesAfterSystemPause() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try await MediaFixtures.makeVideo(in: temp.url)
        let source = try await VideoSource.open(url: url, maxLongSide: 640)
        defer { source.release() }
        source.play()
        #expect(await waitUntil { source.isPlaying })

        source.simulateSystemPause()

        #expect(await waitUntil { source.isPlaying }, "止められても再生に戻る")
        #expect(source.resumeCount == 1)
    }

    @Test("アプリが止めたとき（バックグラウンド・取り出し）は、再生し直さない")
    func doesNotResumeAfterAppPause() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try await MediaFixtures.makeVideo(in: temp.url)
        let source = try await VideoSource.open(url: url, maxLongSide: 640)
        defer { source.release() }
        source.play()
        #expect(await waitUntil { source.isPlaying })

        source.pause()
        try await Task.sleep(for: .milliseconds(300))

        #expect(!source.isPlaying)
        #expect(source.resumeCount == 0)
    }

    @Test("動画でないファイルは、落ちずにエラーになる")
    func notAVideo() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try MediaFixtures.makePNG(in: temp.url, width: 64, height: 36)
        await #expect(throws: (any Error).self) {
            _ = try await VideoSource.open(url: url, maxLongSide: 640)
        }
    }
}

struct StillImageSourceTests {
    @Test("大きな画像は長い辺が上限まで縮小され、毎フレーム同じ画像を返す")
    func downscales() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try MediaFixtures.makePNG(in: temp.url, width: 4000, height: 2000)

        let source = try await StillImageSource.open(url: url, maxLongSide: 1280)
        let frame = try #require(source.frame(at: 0))
        #expect(frame.extent.width == 1280)
        #expect(frame.extent.height == 640)
        #expect(source.frame(at: 10)?.extent == frame.extent)
    }
}

@MainActor
struct DeckControllerTests {
    private func makeController() throws -> (DeckController, Renderer) {
        let renderer = try #require(Renderer())
        return (DeckController(renderer: renderer), renderer)
    }

    private func item(_ kind: MediaKind, url: URL) -> MediaItem {
        MediaItem(id: UUID(), kind: kind, fileName: url.lastPathComponent, addedAt: .now)
    }

    @Test("デッキを指定しないと、選択中のデッキに読み込む")
    func loadsIntoSelectedDeck() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try MediaFixtures.makePNG(in: temp.url, width: 64, height: 36)
        let (decks, renderer) = try makeController()

        decks.selectedDeck = .b
        let image = item(.image, url: url)
        await decks.load(image, url: url)

        #expect(decks.status(of: .b).item == image)
        #expect(decks.status(of: .a).item == nil)
        #expect(renderer.currentState.deckB != nil)
        #expect(renderer.currentState.deckA == nil)
    }

    @Test("動画を読み込むと再生が始まり、取り出すと止まってデッキが空になる")
    func loadAndEjectVideo() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try await MediaFixtures.makeVideo(in: temp.url)
        let (decks, renderer) = try makeController()

        await decks.load(item(.video, url: url), url: url, into: .a)
        let video = try #require(decks.videoSource(of: .a))
        #expect(await waitUntil { video.isPlaying })
        #expect(renderer.currentState.deckA != nil)

        decks.eject(.a)
        #expect(video.isReleased)
        #expect(decks.status(of: .a).item == nil)
        #expect(decks.videoSource(of: .a) == nil)
        #expect(renderer.currentState.deckA == nil)
    }

    @Test("別の素材を読み込むと、前の動画は解放される")
    func replacingReleasesPrevious() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let video = try await MediaFixtures.makeVideo(in: temp.url)
        let image = try MediaFixtures.makePNG(in: temp.url, width: 64, height: 36)
        let (decks, _) = try makeController()

        await decks.load(item(.video, url: video), url: video, into: .a)
        let first = try #require(decks.videoSource(of: .a))
        await decks.load(item(.image, url: image), url: image, into: .a)

        #expect(first.isReleased)
        #expect(decks.status(of: .a).item?.kind == .image)
    }

    @Test("読み込み中に別の素材を選ぶと、後から選んだ方が残る")
    func latestLoadWins() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let videoURL = try await MediaFixtures.makeVideo(in: temp.url)
        let imageURL = try MediaFixtures.makePNG(in: temp.url, width: 64, height: 36)
        let renderer = try #require(Renderer())
        // 動画だけ、開くのに 0.5 秒かかるようにする（大きな動画の読み込み中を再現する）
        let decks = DeckController(renderer: renderer) { item, url, maxLongSide in
            if item.kind == .video {
                try await Task.sleep(for: .milliseconds(500))
            }
            return try await DeckController.openSource(item, url: url, maxLongSide: maxLongSide)
        }
        let video = item(.video, url: videoURL)
        let image = item(.image, url: imageURL)

        let first = Task { await decks.load(video, url: videoURL, into: .a) }
        #expect(await waitUntil { decks.status(of: .a).isLoading })
        await decks.load(image, url: imageURL, into: .a)
        await first.value

        #expect(decks.status(of: .a).item == image)
        #expect(decks.videoSource(of: .a) == nil, "先に選んだ動画は使われずに解放される")
        #expect(!decks.status(of: .a).isLoading)
    }

    @Test("再生速度はデッキごとに覚え、範囲外は丸める")
    func speedPerDeck() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try await MediaFixtures.makeVideo(in: temp.url)
        let (decks, _) = try makeController()

        decks.setSpeed(0.5, for: .a)
        decks.setSpeed(5, for: .b)
        #expect(decks.status(of: .a).speed == 0.5)
        #expect(decks.status(of: .b).speed == 2.0)

        // 読み込んだ動画には、そのデッキの速度がかかる
        await decks.load(item(.video, url: url), url: url, into: .a)
        #expect(decks.videoSource(of: .a)?.speed == 0.5)
    }

    @Test("ライブラリから消す素材を使っているデッキだけを空にする")
    func ejectDecksUsingItem() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let urlA = try MediaFixtures.makePNG(in: temp.url, width: 64, height: 36)
        let urlB = try MediaFixtures.makePNG(in: temp.url, width: 64, height: 36)
        let (decks, _) = try makeController()
        let itemA = item(.image, url: urlA)
        let itemB = item(.image, url: urlB)
        await decks.load(itemA, url: urlA, into: .a)
        await decks.load(itemB, url: urlB, into: .b)

        decks.ejectDecks(using: itemA)

        #expect(decks.status(of: .a).item == nil)
        #expect(decks.status(of: .b).item == itemB)
    }

    @Test("読み込めないファイルでは、落ちずにエラーを知らせる")
    func loadFailure() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = temp.url.appending(path: "missing.mov")
        let (decks, _) = try makeController()

        await decks.load(item(.video, url: url), url: url, into: .a)

        #expect(decks.status(of: .a).item == nil)
        #expect(!decks.status(of: .a).isLoading)
        #expect(decks.errorMessage != nil)
    }

    @Test("バックグラウンドで止め、前面に戻ると再生を再開する")
    func pauseAndResume() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try await MediaFixtures.makeVideo(in: temp.url)
        let (decks, _) = try makeController()
        await decks.load(item(.video, url: url), url: url, into: .a)
        let video = try #require(decks.videoSource(of: .a))

        decks.pauseAll()
        #expect(!video.isPlaying)
        decks.resumeAll()
        #expect(await waitUntil { video.isPlaying })
    }
}
