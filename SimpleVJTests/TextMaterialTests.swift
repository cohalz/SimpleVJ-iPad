import CoreImage
import Foundation
import Testing
import UIKit
@testable import SimpleVJ

struct TextRendererTests {
    private let size = CGSize(width: 1280, height: 720)

    @Test("どのフォントも見つかる（見つからないとシステムの太字になってしまう）", arguments: TextFont.allCases)
    func fontsExist(font: TextFont) {
        guard let name = font.postScriptName else { return }
        #expect(UIFont(name: name, size: 20) != nil, "\(name) が見つからない")
    }

    @Test("指定した大きさで描き、画像は処理解像度の大きさになる")
    func renderSize() throws {
        let image = try #require(TextRenderer.cgImage(TextSpec(text: "VJ"), size: size))
        #expect(image.width == 1280)
        #expect(image.height == 720)
    }

    @Test("文字の高さは、画面の高さ × 指定の割合になる")
    func lineHeightMatchesRatio() {
        let spec = TextSpec(text: "VJ", sizeRatio: 0.2)
        let layout = TextRenderer.layout(spec, in: size)
        // 1 行なので、枠の高さはほぼ 1 行分（画面の高さの 20% = 144）
        #expect(abs(layout.frame.height - 144) < 4)
    }

    @Test("配置に合わせて、枠が上下左右・中央に寄る", arguments: TextPosition.allCases)
    func position(position: TextPosition) {
        let layout = TextRenderer.layout(TextSpec(text: "VJ", sizeRatio: 0.1, position: position), in: size)
        let margin = min(size.width, size.height) * TextRenderer.marginRatio
        switch position.horizontal {
        case 0: #expect(abs(layout.frame.minX - margin) < 1)
        case 1: #expect(abs(layout.frame.maxX - (size.width - margin)) < 1)
        default: #expect(abs(layout.frame.midX - size.width / 2) < 1)
        }
        switch position.vertical {
        case 0: #expect(abs(layout.frame.minY - margin) < 1)
        case 1: #expect(abs(layout.frame.maxY - (size.height - margin)) < 1)
        default: #expect(abs(layout.frame.midY - size.height / 2) < 1)
        }
    }

    @Test("長い文字は画面に入るまで縮める")
    func shrinksToFit() {
        let spec = TextSpec(text: String(repeating: "とても長いテキスト", count: 8), sizeRatio: 0.5)
        let layout = TextRenderer.layout(spec, in: size)
        let margin = min(size.width, size.height) * TextRenderer.marginRatio
        #expect(layout.frame.width <= size.width - margin * 2 + 1)
        #expect(layout.frame.height <= size.height - margin * 2 + 1)
        #expect(layout.frame.minY >= margin - 1)
    }

    @Test("中央に置いた白い文字は、画像の中央付近が明るく、四隅は黒い")
    func drawsText() throws {
        let spec = TextSpec(text: "■■■", sizeRatio: 0.4, position: .center, color: .white)
        let image = try #require(TextRenderer.ciImage(spec, size: size))
        let center = pixel(image, x: 640, y: 360)
        let corner = pixel(image, x: 5, y: 5)
        #expect(center[0] > 200 && center[1] > 200 && center[2] > 200, "中央: \(center)")
        #expect(corner[0] < 10 && corner[1] < 10 && corner[2] < 10, "四隅: \(corner)")
    }

    @Test("空の文字でも落ちず、黒い画像を返す")
    func emptyText() throws {
        let image = try #require(TextRenderer.ciImage(TextSpec(text: "  \n "), size: size))
        let center = pixel(image, x: 640, y: 360)
        #expect(center[0] < 10 && center[1] < 10 && center[2] < 10)
    }

    @Test("大きさは 5〜50% に収める")
    func clampSize() {
        #expect(TextSpec(text: "a", sizeRatio: 2).sizeRatio == 0.5)
        #expect(TextSpec(text: "a", sizeRatio: 0).sizeRatio == 0.05)
        #expect(TextSpec(text: "a", sizeRatio: .nan).sizeRatio == 0.15)
    }
}

@MainActor
struct TextMaterialLibraryTests {
    @Test("文字の素材を追加すると、再起動後も設定ごと残る")
    func persists() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let store = LibraryStore(directories: temp.libraryDirectories)
        let spec = TextSpec(text: "WELCOME\nTO THE PARTY", font: .mincho, sizeRatio: 0.3, position: .bottomTrailing, color: .pink)

        let item = try #require(store.addText(spec))

        let relaunched = LibraryStore(directories: temp.libraryDirectories)
        #expect(relaunched.items.count == 1)
        #expect(relaunched.items.first?.id == item.id)
        #expect(relaunched.items.first?.kind == .text)
        #expect(relaunched.items.first?.text == spec)
    }

    @Test("空の文字は追加しない")
    func rejectsEmpty() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let store = LibraryStore(directories: temp.libraryDirectories)
        #expect(store.addText(TextSpec(text: "   ")) == nil)
        #expect(store.items.isEmpty)
    }

    @Test("文字を直すと保存され、サムネイルが作り直される")
    func update() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let store = LibraryStore(directories: temp.libraryDirectories)
        let item = try #require(store.addText(TextSpec(text: "BEFORE")))
        _ = await store.thumbnail(for: item)
        // メモリ上のサムネイルは、並行して走る別のテストのメモリ警告で消えることがあるので、ディスクで確かめる
        let file = store.thumbnails.fileURL(for: item.id).path(percentEncoded: false)
        #expect(FileManager.default.fileExists(atPath: file))

        let updated = try #require(store.updateText(item.id, spec: TextSpec(text: "AFTER", color: .yellow)))

        #expect(updated.text?.text == "AFTER")
        #expect(!FileManager.default.fileExists(atPath: file), "古いサムネイルは捨てる")
        #expect(!store.thumbnails.isInMemory(id: item.id))
        #expect(LibraryStore(directories: temp.libraryDirectories).items.first?.text?.text == "AFTER")
    }

    @Test("文字の素材を消しても、動画・画像のファイルは消えない")
    func deleteKeepsMediaFiles() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let store = LibraryStore(directories: temp.libraryDirectories)
        let photo = try await store.add(fileAt: try MediaFixtures.makePNG(in: temp.url, width: 64, height: 36), kind: .image)
        let text = try #require(store.addText(TextSpec(text: "BYE")))

        store.delete(text)

        #expect(store.items == [photo])
        #expect(FileManager.default.fileExists(atPath: store.url(for: photo).path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: temp.libraryDirectories.media.path(percentEncoded: false)))
    }

    @Test("古い一覧（文字の素材がない頃の形式）もそのまま読める")
    func readsOldIndex() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let directories = temp.libraryDirectories
        try directories.prepare()
        let png = try MediaFixtures.makePNG(in: temp.url, width: 64, height: 36)
        let id = UUID()
        try FileManager.default.moveItem(at: png, to: directories.media.appending(path: "\(id.uuidString).png"))
        let json = #"[{"id":"\#(id.uuidString)","kind":"image","fileName":"\#(id.uuidString).png","addedAt":0}]"#
        try Data(json.utf8).write(to: directories.index)

        let store = LibraryStore(directories: directories)
        #expect(store.items.count == 1)
        #expect(store.items.first?.text == nil)
    }

    @Test("文字の素材のサムネイルを作れる")
    func thumbnail() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let store = LibraryStore(directories: temp.libraryDirectories)
        let item = try #require(store.addText(TextSpec(text: "THUMB")))
        let image = try #require(await store.thumbnail(for: item))
        #expect(image.size.width > image.size.height)
    }
}

@MainActor
struct TextMaterialDeckTests {
    @Test("文字の素材をデッキに読み込むと、処理解像度の大きさの画像が出る")
    func loadIntoDeck() async throws {
        let renderer = try #require(Renderer())
        let decks = DeckController(renderer: renderer)
        let item = MediaItem(id: UUID(), kind: .text, fileName: "", addedAt: .now, text: TextSpec(text: "DECK"))

        await decks.load(item, url: URL(filePath: "/dev/null"), into: .a)

        let frame = try #require(renderer.currentState.deckA?.frame(at: 0))
        #expect(frame.extent.width == 1280)
        #expect(frame.extent.height == 720)
        #expect(decks.status(of: .a).item == item)
    }

    @Test("直した文字の素材を読み込み中のデッキは、新しい内容に替わる")
    func reloadAfterEdit() async throws {
        let renderer = try #require(Renderer())
        let decks = DeckController(renderer: renderer)
        var item = MediaItem(id: UUID(), kind: .text, fileName: "", addedAt: .now, text: TextSpec(text: "OLD"))
        await decks.load(item, url: URL(filePath: "/dev/null"), into: .b)

        item.text = TextSpec(text: "NEW")
        await decks.reloadDecks(using: item, url: URL(filePath: "/dev/null"))

        #expect(decks.status(of: .b).item?.text?.text == "NEW")
        #expect(decks.status(of: .a).item == nil, "使っていないデッキには読み込まない")
    }

    @Test("設定のない文字の素材は、落ちずにエラーを知らせる")
    func missingSpec() async throws {
        let renderer = try #require(Renderer())
        let decks = DeckController(renderer: renderer)
        let broken = MediaItem(id: UUID(), kind: .text, fileName: "", addedAt: .now, text: nil)
        await decks.load(broken, url: URL(filePath: "/dev/null"), into: .a)
        #expect(decks.status(of: .a).item == nil)
        #expect(decks.errorMessage != nil)
    }
}
