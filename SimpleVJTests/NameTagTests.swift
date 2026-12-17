import CoreImage
import Foundation
import Testing
import UIKit
@testable import SimpleVJ

/// 単色の正方形の PNG を作る（アイコンの代わり）
private func makeIconPNG(in directory: URL, color: UIColor, name: String = "icon.png") throws -> URL {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let data = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64), format: format).pngData { context in
        color.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
    }
    let url = directory.appending(path: name)
    try data.write(to: url)
    return url
}

struct NameTagLayoutTests {
    private let size = CGSize(width: 1280, height: 720)

    @Test("横並び: アイコンの右に名前があり、重ならず、上下の中心がそろう")
    func horizontal() throws {
        let layout = NameTagRenderer.layout(NameTagSpec(name: "DJ NAME"), hasIcon: true, in: size)
        let icon = try #require(layout.icon)
        let name = try #require(layout.name)
        #expect(icon.maxX < name.minX)
        #expect(abs(icon.midY - name.midY) < 1)
        #expect(abs(icon.height - 720 * 0.25) < 1, "アイコンの一辺は名札の高さ")
        #expect(layout.bounds.contains(icon) && layout.bounds.contains(name))
        #expect(abs(layout.bounds.midX - 640) < 1 && abs(layout.bounds.midY - 360) < 1, "真ん中に置く")
    }

    @Test("縦並び: アイコンの下に名前があり、重ならず、左右の中心がそろう")
    func vertical() throws {
        var spec = NameTagSpec(name: "DJ NAME")
        spec.arrangement = .vertical
        let layout = NameTagRenderer.layout(spec, hasIcon: true, in: size)
        let icon = try #require(layout.icon)
        let name = try #require(layout.name)
        #expect(icon.maxY <= name.minY)
        #expect(abs(icon.midX - name.midX) < 1)
    }

    @Test("アイコンがなければ名前だけ、名前が空ならアイコンだけ")
    func partial() {
        let nameOnly = NameTagRenderer.layout(NameTagSpec(name: "DJ"), hasIcon: false, in: size)
        #expect(nameOnly.icon == nil)
        #expect(nameOnly.name != nil)
        let iconOnly = NameTagRenderer.layout(NameTagSpec(name: "  "), hasIcon: true, in: size)
        #expect(iconOnly.name == nil)
        #expect(iconOnly.icon != nil)
    }

    @Test("大きすぎる名札や長い名前は、余白の内側に入るまで縮める", arguments: NameTagArrangement.allCases)
    func shrinksToFit(arrangement: NameTagArrangement) {
        let spec = NameTagSpec(name: "VERY LONG DJ NAME THAT DOES NOT FIT", arrangement: arrangement, sizeRatio: 0.6)
        let layout = NameTagRenderer.layout(spec, hasIcon: true, in: size)
        let margin = 720 * NameTagRenderer.marginRatio
        let inner = CGRect(x: 0, y: 0, width: 1280, height: 720).insetBy(dx: margin - 1, dy: margin - 1)
        #expect(inner.contains(layout.bounds), "\(layout.bounds)")
    }

    @Test("配置: 左下を選ぶと、名札が左下に寄る")
    func position() {
        var spec = NameTagSpec(name: "DJ", sizeRatio: 0.2)
        spec.position = .bottomLeading
        let layout = NameTagRenderer.layout(spec, hasIcon: true, in: size)
        let margin = 720 * NameTagRenderer.marginRatio
        #expect(abs(layout.bounds.minX - margin) < 1)
        #expect(abs(layout.bounds.maxY - (720 - margin)) < 1)
    }

    @Test("大きさは 10〜60% に丸める")
    func clamp() {
        #expect(NameTagSpec(name: "A", sizeRatio: 5).sizeRatio == 0.6)
        #expect(NameTagSpec(name: "A", sizeRatio: 0).sizeRatio == 0.1)
        #expect(NameTagSpec.clampSize(.nan) == 0.25)
    }
}

struct NameTagRenderTests {
    @Test("アイコンを丸く切り抜いて描き、範囲を知らせる。背景は透明")
    func rendersIconAndName() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let iconURL = try makeIconPNG(in: temp.url, color: .red)
        let spec = NameTagSpec(name: "DJ")
        let source = try await NameTagSource.open(spec, iconURL: iconURL, maxLongSide: 1280, transparent: true)
        let image = try #require(source.frame(at: 0))
        let layout = NameTagRenderer.layout(spec, hasIcon: true, in: CGSize(width: 1280, height: 720))
        let icon = try #require(layout.icon)

        // UIKit の座標（左上が原点）を Core Image の座標（左下が原点）に直して調べる
        let center = pixel(image, x: icon.midX, y: 720 - icon.midY)
        #expect(isClose(center, (255, 0, 0)), "アイコンの真ん中は赤: \(center)")
        let corner = pixel(image, x: icon.minX + 3, y: 720 - (icon.minY + 3))
        #expect(corner[3] == 0, "丸く切り抜くので、四角の角は透明")
        #expect(pixel(image, x: 10, y: 10)[3] == 0, "背景は透明")

        let bounds = try #require(source.contentBounds)
        #expect(bounds.contains(CGPoint(x: icon.midX, y: 720 - icon.midY)))
        #expect(bounds.width < 1280 / 2, "範囲は名札のまわりだけ")
    }

    @Test("アイコンが読めなければ、名前だけの名札にする（落ちない）")
    func missingIcon() async throws {
        let source = try await NameTagSource.open(NameTagSpec(name: "DJ"), iconURL: URL(filePath: "/nonexistent.png"), maxLongSide: 640)
        #expect(source.frame(at: 0) != nil)
        #expect(source.contentBounds != nil)
    }
}

@MainActor
struct NameTagLibraryTests {
    @Test("名札を追加するとアイコンを写して持ち、保存して読み直しても同じになる")
    func addAndReload() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let iconURL = try makeIconPNG(in: temp.url, color: .blue)
        let store = LibraryStore(directories: temp.libraryDirectories)
        let spec = NameTagSpec(name: "DJ", font: .futura, color: .yellow, iconShape: .square, arrangement: .vertical, sizeRatio: 0.3, position: .top)
        let item = try store.addNameTag(spec, iconFrom: iconURL)

        #expect(item.kind == .nameTag)
        #expect(!item.fileName.isEmpty)
        #expect(FileManager.default.fileExists(atPath: store.url(for: item).path(percentEncoded: false)))
        try FileManager.default.removeItem(at: iconURL)
        #expect(FileManager.default.fileExists(atPath: store.url(for: item).path(percentEncoded: false)), "元の画像を消しても写しは残る")

        let reloaded = LibraryStore(directories: temp.libraryDirectories)
        #expect(reloaded.items.first { $0.id == item.id }?.nameTag == spec)
    }

    @Test("アイコンを変えると古い写しを消し、外すとファイルなしになる。削除で写しも消える")
    func updateIcon() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let red = try makeIconPNG(in: temp.url, color: .red, name: "red.png")
        let green = try makeIconPNG(in: temp.url, color: .green, name: "green.png")
        let store = LibraryStore(directories: temp.libraryDirectories)
        let item = try store.addNameTag(NameTagSpec(name: "DJ"), iconFrom: red)
        let firstIcon = store.url(for: item)

        let kept = try #require(try store.updateNameTag(item.id, spec: NameTagSpec(name: "DJ 2"), icon: .keep))
        #expect(kept.fileName == item.fileName)
        #expect(kept.nameTag?.name == "DJ 2")

        let replaced = try #require(try store.updateNameTag(item.id, spec: NameTagSpec(name: "DJ 2"), icon: .copy(green)))
        #expect(replaced.fileName != item.fileName)
        #expect(!FileManager.default.fileExists(atPath: firstIcon.path(percentEncoded: false)), "古い写しは消す")
        let secondIcon = store.url(for: replaced)
        #expect(FileManager.default.fileExists(atPath: secondIcon.path(percentEncoded: false)))

        let removed = try #require(try store.updateNameTag(item.id, spec: NameTagSpec(name: "DJ 2"), icon: .remove))
        #expect(removed.fileName.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: secondIcon.path(percentEncoded: false)))

        let again = try #require(try store.updateNameTag(item.id, spec: NameTagSpec(name: "DJ 2"), icon: .copy(red)))
        let thirdIcon = store.url(for: again)
        store.delete(again)
        #expect(!FileManager.default.fileExists(atPath: thirdIcon.path(percentEncoded: false)), "削除で写しも消える")
        #expect(FileManager.default.fileExists(atPath: temp.libraryDirectories.media.path(percentEncoded: false)), "メディアのフォルダーは残る")
    }

    @Test("アイコンなしの名札を消しても、メディアのフォルダーは消えない")
    func deleteWithoutIcon() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let store = LibraryStore(directories: temp.libraryDirectories)
        let item = try store.addNameTag(NameTagSpec(name: "DJ"), iconFrom: nil)
        store.delete(item)
        #expect(FileManager.default.fileExists(atPath: temp.libraryDirectories.media.path(percentEncoded: false)))
    }

    @Test("アイコンの写しが消えていても、名札は一覧に残る")
    func keepsWhenIconMissing() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let iconURL = try makeIconPNG(in: temp.url, color: .red)
        let store = LibraryStore(directories: temp.libraryDirectories)
        let item = try store.addNameTag(NameTagSpec(name: "DJ"), iconFrom: iconURL)
        try FileManager.default.removeItem(at: store.url(for: item))
        #expect(LibraryIndex.load(from: temp.libraryDirectories).contains { $0.id == item.id })
    }

    @Test("名札がない古い一覧もそのまま読める")
    func decodesOldIndex() throws {
        let json = #"[{"id":"7C2A9F0E-1B2C-4D3E-8F90-123456789ABC","kind":"text","fileName":"","addedAt":0,"text":{"text":"A","font":"gothic","sizeRatio":0.15,"position":"center","color":"white"}}]"#
        let items = try JSONDecoder().decode([MediaItem].self, from: Data(json.utf8))
        #expect(items.first?.nameTag == nil)
        #expect(items.first?.text?.text == "A")
    }

    @Test("デッキの読み込みで名札を開ける（アイコンあり・なし）")
    func opensAsSource() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let iconURL = try makeIconPNG(in: temp.url, color: .red)
        let store = LibraryStore(directories: temp.libraryDirectories)
        let withIcon = try store.addNameTag(NameTagSpec(name: "DJ"), iconFrom: iconURL)
        let withoutIcon = try store.addNameTag(NameTagSpec(name: "DJ"), iconFrom: nil)
        for item in [withIcon, withoutIcon] {
            let source = try await DeckController.openSource(item, url: store.url(for: item), maxLongSide: 640, transparentText: true)
            #expect(source is NameTagSource)
            #expect(source.contentBounds != nil)
        }
        #expect(await store.thumbnail(for: withIcon) != nil)
    }
}
