import CoreImage
import Foundation
import Testing
@testable import SimpleVJ

@MainActor
struct LoadTargetTests {
    /// 読み込みを待たずに単色の素材を返す、デッキとオーバーレイ
    private func makeControllers() -> (DeckController, OverlayLayers) {
        let opener: DeckController.SourceOpener = { _, _, _ in SolidSource(color: CIColor(red: 1, green: 0, blue: 0)) }
        return (DeckController(renderer: nil, openSource: opener), OverlayLayers(renderer: nil, openSource: opener))
    }

    private func textItem() -> MediaItem {
        MediaItem(id: UUID(), kind: .text, fileName: "", addedAt: .now, text: TextSpec(text: "A"))
    }

    @Test("最初の読み込み先はデッキ A")
    func initial() {
        let (decks, _) = makeControllers()
        #expect(decks.loadTarget == .deck(.a))
        #expect(decks.selectedDeck == .a)
    }

    @Test("デッキを選ぶと読み込み先になり、オーバーレイを選んでも最後のデッキは覚えておく")
    func remembersDeck() {
        let (decks, _) = makeControllers()
        decks.selectedDeck = .b
        #expect(decks.loadTarget == .deck(.b))
        decks.loadTarget = .overlay(1)
        #expect(decks.loadTarget == .overlay(1))
        #expect(decks.selectedDeck == .b, "デッキを指定しない読み込みは、最後に選んだデッキに入る")
    }

    @Test("読み込み先がオーバーレイのレイヤーなら、素材はそのレイヤーにだけ入り、デッキは変わらない", arguments: [0, 1, 2])
    func loadsIntoOverlay(layer: Int) async {
        let (decks, overlay) = makeControllers()
        let item = textItem()
        await MaterialLoader.load(item, url: URL(filePath: "/dev/null"), into: .overlay(layer), decks: decks, overlay: overlay)
        #expect(overlay.layers.map { $0.item == item } == (0..<3).map { $0 == layer })
        #expect(decks.status(of: .a).item == nil)
        #expect(decks.status(of: .b).item == nil)
    }

    @Test("読み込み先がデッキなら、そのデッキに入り、オーバーレイは変わらない", arguments: DeckID.allCases)
    func loadsIntoDeck(deck: DeckID) async {
        let (decks, overlay) = makeControllers()
        let item = textItem()
        await MaterialLoader.load(item, url: URL(filePath: "/dev/null"), into: .deck(deck), decks: decks, overlay: overlay)
        #expect(decks.status(of: deck).item == item)
        #expect(overlay.layers.allSatisfy { $0.item == nil })
    }

    @Test("ドラッグで渡された ID の素材を探して入れる。知らない ID なら何もしない")
    func loadsByID() async throws {
        let temp = try TemporaryDirectory()
        let library = LibraryStore(directories: temp.libraryDirectories)
        let item = library.addLogo()
        let (decks, overlay) = makeControllers()

        #expect(await MaterialLoader.load(id: item.id.uuidString, into: .overlay(2), library: library, decks: decks, overlay: overlay))
        #expect(overlay.layer(2).item?.id == item.id)

        #expect(await !MaterialLoader.load(id: UUID().uuidString, into: .deck(.a), library: library, decks: decks, overlay: overlay))
        #expect(await !MaterialLoader.load(id: "not-a-uuid", into: .deck(.a), library: library, decks: decks, overlay: overlay))
        #expect(decks.status(of: .a).item == nil)
    }
}
