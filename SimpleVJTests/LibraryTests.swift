import Foundation
import Testing
import UIKit
@testable import SimpleVJ

@MainActor
struct LibraryStoreTests {
    private func fileExists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    @Test("画像を登録すると、サンドボックスに移されて一覧に載る")
    func addImage() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let store = LibraryStore(directories: temp.libraryDirectories)
        let staged = try MediaFixtures.makePNG(in: temp.url)

        let item = try await store.add(fileAt: staged, kind: .image)

        #expect(store.items == [item])
        #expect(item.kind == .image)
        #expect(item.duration == nil)
        #expect(fileExists(store.url(for: item)))
        #expect(!fileExists(staged), "一時置き場のファイルは移動されて残らない")
    }

    @Test("動画を登録すると、長さも記録される")
    func addVideo() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let store = LibraryStore(directories: temp.libraryDirectories)
        let staged = try await MediaFixtures.makeVideo(in: temp.url, frameCount: 60)

        let item = try await store.add(fileAt: staged, kind: .video)

        let duration = try #require(item.duration)
        #expect(abs(duration - 2.0) < 0.1)
        #expect(item.fileName.hasSuffix(".mov"))
    }

    @Test("アプリを再起動しても、一覧と並び順が残る")
    func persistsAcrossLaunches() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let first = LibraryStore(directories: temp.libraryDirectories)
        var added: [MediaItem] = []
        for _ in 0..<3 {
            added.append(try await first.add(fileAt: try MediaFixtures.makePNG(in: temp.url, width: 64, height: 36), kind: .image))
        }

        let relaunched = LibraryStore(directories: temp.libraryDirectories)
        #expect(relaunched.items.map(\.id) == added.map(\.id))
    }

    @Test("削除すると、ファイル・サムネイル・一覧から消え、再起動後も戻らない")
    func delete() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let store = LibraryStore(directories: temp.libraryDirectories)
        let keep = try await store.add(fileAt: try MediaFixtures.makePNG(in: temp.url, width: 64, height: 36), kind: .image)
        let target = try await store.add(fileAt: try MediaFixtures.makePNG(in: temp.url, width: 64, height: 36), kind: .image)
        _ = await store.thumbnail(for: target)
        #expect(fileExists(store.thumbnails.fileURL(for: target.id)))

        store.delete(target)

        #expect(store.items == [keep])
        #expect(!fileExists(store.url(for: target)))
        #expect(!fileExists(store.thumbnails.fileURL(for: target.id)))
        #expect(LibraryStore(directories: temp.libraryDirectories).items == [keep])
    }

    @Test("実体のファイルが消えた項目は、読み込み時に取り除く")
    func dropsMissingFiles() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let store = LibraryStore(directories: temp.libraryDirectories)
        let keep = try await store.add(fileAt: try MediaFixtures.makePNG(in: temp.url, width: 64, height: 36), kind: .image)
        let lost = try await store.add(fileAt: try MediaFixtures.makePNG(in: temp.url, width: 64, height: 36), kind: .image)
        try FileManager.default.removeItem(at: store.url(for: lost))

        #expect(LibraryStore(directories: temp.libraryDirectories).items == [keep])
    }

    @Test("一覧のファイルが壊れていても落ちず、空のライブラリで始まる")
    func corruptedIndex() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let directories = temp.libraryDirectories
        try directories.prepare()
        try Data("{ not json".utf8).write(to: directories.index)

        let store = LibraryStore(directories: directories)
        #expect(store.items.isEmpty)
    }

    @Test("素材のディレクトリは iCloud バックアップの対象から外す")
    func mediaExcludedFromBackup() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let directories = temp.libraryDirectories
        try directories.prepare()
        let values = try directories.media.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }
}

struct ThumbnailTests {
    @Test("画像のサムネイルは長い辺が 320 ピクセル以下")
    func imageThumbnail() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try MediaFixtures.makePNG(in: temp.url, width: 1600, height: 900)
        let image = try await ThumbnailGenerator.make(url: url, kind: .image)
        #expect(max(image.width, image.height) <= 320)
        #expect(image.width > image.height, "縦横比を保つ")
    }

    @Test("動画のサムネイルを作れる")
    func videoThumbnail() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try await MediaFixtures.makeVideo(in: temp.url, width: 640, height: 360)
        let image = try await ThumbnailGenerator.make(url: url, kind: .video)
        #expect(max(image.width, image.height) <= 320)
    }

    @Test("壊れたファイルではサムネイルを作らず nil を返す（落ちない）")
    func brokenFile() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = temp.url.appending(path: "broken.mov")
        try Data("broken".utf8).write(to: url)
        let cache = ThumbnailCache(directory: temp.url.appending(path: "Thumbnails"))
        let item = MediaItem(id: UUID(), kind: .video, fileName: "broken.mov", addedAt: .now)
        #expect(await cache.image(for: item, mediaURL: url) == nil)
    }

    @Test("メモリから捨てても、ディスクから読み直せる")
    func purgeMemoryKeepsDisk() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = try MediaFixtures.makePNG(in: temp.url, width: 640, height: 360)
        let cache = ThumbnailCache(directory: temp.url.appending(path: "Thumbnails"))
        let item = MediaItem(id: UUID(), kind: .image, fileName: url.lastPathComponent, addedAt: .now)

        #expect(await cache.image(for: item, mediaURL: url) != nil)
        #expect(cache.isInMemory(id: item.id))

        cache.purgeMemory()
        #expect(!cache.isInMemory(id: item.id))

        // 元のファイルを消しても、ディスクのサムネイルから読める
        try FileManager.default.removeItem(at: url)
        #expect(await cache.image(for: item, mediaURL: url) != nil)
    }
}
