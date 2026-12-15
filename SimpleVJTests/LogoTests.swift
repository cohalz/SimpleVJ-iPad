import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import SimpleVJ

struct SVGPathTests {
    private func approx(_ a: CGFloat, _ b: CGFloat, _ tolerance: CGFloat = 0.01) -> Bool {
        abs(a - b) <= tolerance
    }

    @Test("絶対座標の四角は、外枠が 10×10 になる")
    func absoluteSquare() throws {
        let path = try SVGPath.parse("M0,0 L10,0 L10,10 L0,10 Z")
        #expect(path.boundingBoxOfPath == CGRect(x: 0, y: 0, width: 10, height: 10))
    }

    @Test("相対座標（m・h・v）は直前の点から進む")
    func relativeCommands() throws {
        let path = try SVGPath.parse("m5,5 h10 v10 h-10 z")
        #expect(path.boundingBoxOfPath == CGRect(x: 5, y: 5, width: 10, height: 10))
    }

    @Test("区切りなしで続く数字（-6.608.957）を 2 つの数字として読む")
    func compactNumbers() throws {
        let path = try SVGPath.parse("M0,0l-6.608.957")
        #expect(approx(path.currentPoint.x, -6.608))
        #expect(approx(path.currentPoint.y, 0.957))
    }

    @Test("M の後に続く座標は直線として読む")
    func implicitLineTo() throws {
        let path = try SVGPath.parse("M0,0 10,0 10,10")
        #expect(path.boundingBoxOfPath == CGRect(x: 0, y: 0, width: 10, height: 10))
    }

    @Test("弧は終点に着き、半円の高さは半径になる", arguments: ["M0,0 a5,5 0 0,0 10,0", "M0,0a5,5,0,0010,0", "M0,0 A5 5 0 0 1 10 0"])
    func arc(data: String) throws {
        let path = try SVGPath.parse(data)
        #expect(approx(path.currentPoint.x, 10))
        #expect(approx(path.currentPoint.y, 0))
        #expect(approx(path.boundingBoxOfPath.height, 5, 0.05))
        #expect(approx(path.boundingBoxOfPath.width, 10, 0.05))
    }

    @Test("半径が足りない弧は、終点に届くまで半径を広げる")
    func arcTooSmall() throws {
        let path = try SVGPath.parse("M0,0 A1,1 0 0,0 10,0")
        #expect(approx(path.currentPoint.x, 10))
        #expect(approx(path.boundingBoxOfPath.height, 5, 0.05))
    }

    @Test("3 次ベジェ（C・S）は終点に着く")
    func cubic() throws {
        let path = try SVGPath.parse("M0,0 C0,10 10,10 10,0 S20,-10 20,0")
        #expect(path.currentPoint == CGPoint(x: 20, y: 0))
    }

    @Test("知らない命令や、数字が足りない命令はエラーにする", arguments: ["X10,10", "M10", "10,10", "M0,0 A5,5 0 2 0 10,0"])
    func errors(data: String) {
        #expect(throws: SVGPath.ParseError.self) { try SVGPath.parse(data) }
    }
}

struct LogoTests {
    private let canvas = CGSize(width: 320, height: 180)

    /// 画像の画素を左上から読む（RGBA、1 画素 4 バイト）
    private func pixels(_ image: CGImage) -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = CGContext(
            data: &buffer, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return buffer
    }

    @Test("アプリに入れたロゴのパスを読め、横長の形になる")
    func bundledLogo() throws {
        let path = try #require(BundledLogo.path)
        let bounds = path.boundingBoxOfPath
        #expect(abs(bounds.minX) < 0.001 && abs(bounds.minY) < 0.001, "左上が原点にそろっている")
        #expect(bounds.width / bounds.height > 2 && bounds.width / bounds.height < 4, "\(bounds)")
    }

    @Test("ロゴは指定した割合の幅で、指定した位置に置く")
    func frame() {
        let logo = CGSize(width: 200, height: 100)
        var spec = LogoSpec(sizeRatio: 0.5, position: .center)
        var rect = LogoRenderer.frame(spec, in: canvas, logoSize: logo)
        #expect(rect.width == 160)
        #expect(rect.height == 80)
        #expect(abs(rect.midX - 160) < 0.001 && abs(rect.midY - 90) < 0.001)

        spec.position = .topLeading
        rect = LogoRenderer.frame(spec, in: canvas, logoSize: logo)
        // 余白は短い辺 180 の 5% = 9
        #expect(rect.origin == CGPoint(x: 9, y: 9))
    }

    @Test("大きすぎる指定は、余白の内側に入るまで縮める")
    func frameFits() {
        let logo = CGSize(width: 100, height: 100)
        let rect = LogoRenderer.frame(LogoSpec(sizeRatio: 0.9), in: canvas, logoSize: logo)
        #expect(rect.height <= 180 - 18 + 0.001)
        #expect(rect.minY >= 9 - 0.001)
    }

    @Test("大きさは 0.1〜0.9 に収める")
    func sizeClamp() {
        var spec = LogoSpec()
        spec.sizeRatio = 5
        #expect(spec.sizeRatio == 0.9)
        spec.sizeRatio = -1
        #expect(spec.sizeRatio == 0.1)
    }

    @Test("透明な背景で描くと、ロゴは指定の色で枠の中だけに描かれ、外は透明になる")
    func render() throws {
        let spec = LogoSpec(color: .red, sizeRatio: 0.5, position: .center)
        let image = try #require(LogoRenderer.cgImage(spec, size: canvas, transparent: true))
        let rect = LogoRenderer.frame(spec, in: canvas)
        let data = pixels(image)
        var inside = 0
        var outside = 0
        var redOnly = true
        for y in 0..<image.height {
            for x in 0..<image.width {
                let i = (y * image.width + x) * 4
                guard data[i + 3] > 200 else { continue }
                if rect.insetBy(dx: -1, dy: -1).contains(CGPoint(x: x, y: y)) {
                    inside += 1
                    if data[i] < 200 || data[i + 1] > 80 { redOnly = false }
                } else {
                    outside += 1
                }
            }
        }
        // 枠 160×約 70 の 1 割以上が塗られている（文字の形なので全部は埋まらない）
        #expect(Double(inside) > rect.width * rect.height * 0.1, "\(inside)")
        #expect(outside == 0)
        #expect(redOnly)
    }

    @Test("黒い背景で描くと、ロゴの外は黒")
    func renderOpaque() throws {
        let image = try #require(LogoRenderer.cgImage(LogoSpec(position: .center), size: canvas))
        let data = pixels(image)
        // 左上の角（余白の中）
        #expect(Array(data[0..<4]) == [0, 0, 0, 255])
    }

    @Test("デッキにはロゴを処理解像度の 16:9 で読み込む")
    @MainActor
    func openSource() async throws {
        let item = MediaItem(id: UUID(), kind: .logo, fileName: "", addedAt: .now, logo: LogoSpec())
        let source = try await DeckController.openSource(item, url: URL(filePath: "/dev/null"), maxLongSide: 1280, transparentText: true)
        let frame = try #require(source.frame(at: 0))
        #expect(frame.extent.size == CGSize(width: 1280, height: 720))
    }
}

@MainActor
struct LogoLibraryTests {
    @Test("初回だけロゴを入れ、消しても次の起動では戻さない")
    func defaultLogoOnce() throws {
        let temp = try TemporaryDirectory()
        let store = LibraryStore(directories: temp.libraryDirectories)
        #expect(store.addDefaultLogoIfNeeded())
        #expect(store.items.map(\.kind) == [.logo])

        store.delete(store.items[0])
        // 起動し直したつもりで、同じフォルダーで作り直す
        let reopened = LibraryStore(directories: temp.libraryDirectories)
        #expect(!reopened.addDefaultLogoIfNeeded())
        #expect(reopened.items.isEmpty)
    }

    @Test("ロゴの設定は保存され、起動し直しても残る")
    func persists() throws {
        let temp = try TemporaryDirectory()
        let store = LibraryStore(directories: temp.libraryDirectories)
        let item = store.addLogo()
        let spec = LogoSpec(color: .cyan, sizeRatio: 0.3, position: .bottomTrailing)
        #expect(store.updateLogo(item.id, spec: spec)?.logo == spec)

        let reopened = LibraryStore(directories: temp.libraryDirectories)
        #expect(reopened.items.count == 1)
        #expect(reopened.items.first?.logo == spec)
    }

    @Test("ロゴを消してもメディアのフォルダーは消さない")
    func deleteKeepsMediaFolder() throws {
        let temp = try TemporaryDirectory()
        let store = LibraryStore(directories: temp.libraryDirectories)
        let item = store.addLogo()
        store.delete(item)
        #expect(FileManager.default.fileExists(atPath: temp.libraryDirectories.media.path(percentEncoded: false)))
    }
}
