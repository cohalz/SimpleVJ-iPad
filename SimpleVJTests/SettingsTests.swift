import Foundation
import Testing
@testable import SimpleVJ

/// メモリ上の設定の保存先（テストで端末の設定ファイルを汚さないため）
private final class MemoryStorage: SettingsStorage {
    private var values: [String: Any] = [:]
    func object(forKey key: String) -> Any? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
}

@MainActor
struct SettingsControllerTests {
    @Test("既定値は 720p・30fps・ミュート・音量 100%で、Renderer にかかる")
    func defaults() throws {
        let renderer = try #require(Renderer())
        let settings = SettingsController(defaults: MemoryStorage(), renderer: renderer, decks: nil)

        #expect(settings.resolution == .hd720)
        #expect(settings.frameRate == 30)
        #expect(!settings.audioEnabled)
        #expect(settings.audioVolume == 1)
        #expect(renderer.currentState.resolution == .hd720)
        #expect(renderer.frameRate == 30)
    }

    @Test("変えた設定は Renderer にかかり、アプリを起動し直しても残る")
    func persistsAndApplies() throws {
        let defaults = MemoryStorage()
        let renderer = try #require(Renderer())
        let settings = SettingsController(defaults: defaults, renderer: renderer, decks: nil)

        settings.resolution = .hd1080
        settings.frameRate = 60
        settings.audioEnabled = true
        settings.audioVolume = 0.4
        #expect(renderer.currentState.resolution == .hd1080)
        #expect(renderer.frameRate == 60)

        let relaunchedRenderer = try #require(Renderer())
        let relaunched = SettingsController(defaults: defaults, renderer: relaunchedRenderer, decks: nil)
        #expect(relaunched.resolution == .hd1080)
        #expect(relaunched.frameRate == 60)
        #expect(relaunched.audioEnabled)
        #expect(relaunched.audioVolume == 0.4)
        #expect(relaunchedRenderer.currentState.resolution == .hd1080)
        #expect(relaunchedRenderer.frameRate == 60)
    }

    @Test("保存された値が壊れていても、既定値で始まる")
    func invalidSavedValues() throws {
        let defaults = MemoryStorage()
        defaults.set("8k", forKey: "settings.resolution")
        defaults.set(24, forKey: "settings.frameRate")
        defaults.set(7.5, forKey: "settings.audioVolume")

        let settings = SettingsController(defaults: defaults, renderer: nil, decks: nil)
        #expect(settings.resolution == .hd720)
        #expect(settings.frameRate == 30)
        #expect(settings.audioVolume == 1)
    }

    @Test("対応していないフレームレート・範囲外の音量は丸める")
    func clamps() {
        let settings = SettingsController(defaults: MemoryStorage(), renderer: nil, decks: nil)
        settings.frameRate = 120
        #expect(settings.frameRate == 30)
        settings.audioVolume = -1
        #expect(settings.audioVolume == 0)
        settings.audioVolume = .nan
        #expect(settings.audioVolume == 1)
    }

    @Test("素材音声の設定は、読み込み済みの動画と、後から読み込む動画の両方にかかる")
    func audioAppliesToVideos() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try await MediaFixtures.makeVideo(in: temp.url)
        let renderer = try #require(Renderer())
        let decks = DeckController(renderer: renderer)
        let settings = SettingsController(defaults: MemoryStorage(), renderer: renderer, decks: decks)
        let item = MediaItem(id: UUID(), kind: .video, fileName: url.lastPathComponent, addedAt: .now)

        await decks.load(item, url: url, into: .a)
        let first = try #require(decks.videoSource(of: .a))
        #expect(first.isMuted, "既定はミュート")

        settings.audioEnabled = true
        settings.audioVolume = 0.5
        #expect(!first.isMuted)
        #expect(first.volume == 0.5)

        await decks.load(item, url: url, into: .b)
        let second = try #require(decks.videoSource(of: .b))
        #expect(!second.isMuted)
        #expect(second.volume == 0.5)
    }

    @Test("処理解像度を上げると、デッキの素材を新しい解像度で読み込み直す")
    func resolutionReloadsDecks() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try MediaFixtures.makePNG(in: temp.url, width: 4000, height: 2000)
        let renderer = try #require(Renderer())
        let decks = DeckController(renderer: renderer)
        let settings = SettingsController(defaults: MemoryStorage(), renderer: renderer, decks: decks)
        let item = MediaItem(id: UUID(), kind: .image, fileName: url.lastPathComponent, addedAt: .now)

        await decks.load(item, url: url, into: .a)
        #expect(renderer.currentState.deckA?.frame(at: 0)?.extent.width == 1280)

        settings.resolution = .hd1080
        await settings.reloadTask?.value
        #expect(renderer.currentState.deckA?.frame(at: 0)?.extent.width == 1920)
        #expect(decks.status(of: .a).item == item)
    }

    @Test("空のデッキは読み込み直さない（取り出したデッキが戻ってこない）")
    func reloadSkipsEjectedDecks() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try MediaFixtures.makePNG(in: temp.url, width: 64, height: 36)
        let renderer = try #require(Renderer())
        let decks = DeckController(renderer: renderer)
        let settings = SettingsController(defaults: MemoryStorage(), renderer: renderer, decks: decks)
        let item = MediaItem(id: UUID(), kind: .image, fileName: url.lastPathComponent, addedAt: .now)
        await decks.load(item, url: url, into: .a)
        decks.eject(.a)

        settings.resolution = .hd1080
        await settings.reloadTask?.value
        #expect(decks.status(of: .a).item == nil)
        #expect(renderer.currentState.deckA == nil)
    }
}
