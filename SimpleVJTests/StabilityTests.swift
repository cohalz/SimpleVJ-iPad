import AVFoundation
import Foundation
import Testing
import UIKit
@testable import SimpleVJ

/// 長く動かしても落ちないための確認のうち、テストで確かめられるもの
@MainActor
struct StabilityTests {
    // MARK: - 端末が熱くなったとき

    @Test("温度が serious で 30fps、critical で 20fps まで下げ、設定より上げることはない", arguments: [
        (60, ProcessInfo.ThermalState.nominal, 60),
        (60, .fair, 60),
        (60, .serious, 30),
        (60, .critical, 20),
        (30, .serious, 30),
        (30, .critical, 20),
    ])
    func thermalFrameRate(setting: Int, state: ProcessInfo.ThermalState, expected: Int) {
        #expect(SettingsController.frameRate(setting: setting, thermalState: state) == expected)
    }

    @Test("温度が上がると Renderer のフレームレートが下がり、下がると設定値に戻る")
    func thermalAppliesToRenderer() throws {
        let renderer = try #require(Renderer())
        let settings = SettingsController(defaults: MemoryStorageForStability(), renderer: renderer, decks: nil)
        settings.updateThermalState(.nominal)
        settings.frameRate = 60
        #expect(renderer.frameRate == 60)
        #expect(!settings.isThrottled)

        settings.updateThermalState(.serious)
        #expect(renderer.frameRate == 30)
        #expect(settings.isThrottled)

        // 熱いあいだに設定を変えても、温度の上限は守る
        settings.frameRate = 60
        #expect(renderer.frameRate == 30)

        settings.updateThermalState(.nominal)
        #expect(renderer.frameRate == 60)
        #expect(!settings.isThrottled)
    }

    // MARK: - メモリ警告

    @Test("メモリ警告を受けると、メモリ上のサムネイルを捨てる")
    func memoryWarningPurgesThumbnails() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let store = LibraryStore(directories: temp.libraryDirectories)
        let item = try await store.add(fileAt: try MediaFixtures.makePNG(in: temp.url, width: 64, height: 36), kind: .image)
        _ = await store.thumbnail(for: item)
        #expect(store.thumbnails.isInMemory(id: item.id))

        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)

        #expect(!store.thumbnails.isInMemory(id: item.id))
        // ディスクには残っているので、また表示できる
        #expect(await store.thumbnail(for: item) != nil)
    }

    @Test("描画のキャッシュを捨てても、続けて描ける")
    func purgeRendererCaches() throws {
        let renderer = try #require(Renderer())
        renderer.purgeCaches()
        renderer.purgeCaches()
        var state = PipelineState()
        state.masterEffects = [ConfiguredEffect(kind: .blur, parameters: EffectKind.blur.defaultParameters)]
        _ = pixel(Compositor.compose(state, time: 0), x: 10, y: 10)
    }

    // MARK: - 素材の切り替え

    @Test("素材を 100 回切り替えても、使い終わった動画はすべて解放される")
    func hundredSwitchesReleaseEverything() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let videoURL = try await MediaFixtures.makeVideo(in: temp.url, frameCount: 15)
        let imageURL = try MediaFixtures.makePNG(in: temp.url, width: 64, height: 36)
        let renderer = try #require(Renderer())
        let decks = DeckController(renderer: renderer)
        let video = MediaItem(id: UUID(), kind: .video, fileName: videoURL.lastPathComponent, addedAt: .now)
        let image = MediaItem(id: UUID(), kind: .image, fileName: imageURL.lastPathComponent, addedAt: .now)

        // 作った VideoSource を弱参照で覚えておき、最後にすべて消えているかを見る
        final class Weak { weak var value: VideoSource? }
        var created: [Weak] = []
        for index in 0..<100 {
            let deck: DeckID = index.isMultiple(of: 2) ? .a : .b
            // 動画と画像を交互に読み込む
            if index % 4 < 2 {
                await decks.load(video, url: videoURL, into: deck)
                let ref = Weak()
                ref.value = decks.videoSource(of: deck)
                created.append(ref)
            } else {
                await decks.load(image, url: imageURL, into: deck)
            }
        }
        decks.eject(.a)
        decks.eject(.b)

        #expect(created.count == 50)
        let allReleased = await waitUntil(timeout: 5) {
            created.allSatisfy { $0.value == nil }
        }
        #expect(allReleased, "解放されずに残った VideoSource: \(created.filter { $0.value != nil }.count) 個")
        #expect(renderer.currentState.deckA == nil)
        #expect(renderer.currentState.deckB == nil)
    }

    // MARK: - 大きな動画

    @Test("4K の動画は、処理解像度の長い辺まで縮小してデコードする", arguments: [
        AVVideoCodecType.h264, AVVideoCodecType.hevc,
    ])
    func fourKVideoIsScaledDown(codec: AVVideoCodecType) async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try await MediaFixtures.makeVideo(in: temp.url, width: 3840, height: 2160, frameCount: 10, codec: codec)

        let source = try await VideoSource.open(url: url, maxLongSide: 1280)
        defer { source.release() }
        source.play()

        #expect(await waitUntil { source.frame(at: 0) != nil })
        let frame = try #require(source.frame(at: 0))
        #expect(frame.extent.width == 1280)
        #expect(frame.extent.height == 720)
    }
}

/// メモリ上の設定の保存先
private final class MemoryStorageForStability: SettingsStorage {
    private var values: [String: Any] = [:]
    func object(forKey key: String) -> Any? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
}
