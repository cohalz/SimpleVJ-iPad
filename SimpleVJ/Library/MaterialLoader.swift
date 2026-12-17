import Foundation

/// 素材を、デッキ A・B かオーバーレイのレイヤーに入れる（ライブラリのタップとドラッグで使う）
@MainActor
enum MaterialLoader {
    static func load(_ item: MediaItem, url: URL, into target: LoadTarget, decks: DeckController, overlay: OverlayLayers) async {
        switch target {
        case .deck(let deck):
            await decks.load(item, url: url, into: deck)
        case .overlay(let layer):
            await overlay.load(item, url: url, into: layer)
        }
    }

    /// ドラッグで渡された ID の素材を入れる。見つからなければ false
    @discardableResult
    static func load(id: String, into target: LoadTarget, library: LibraryStore, decks: DeckController, overlay: OverlayLayers) async -> Bool {
        guard let item = library.item(withID: id) else { return false }
        await load(item, url: library.url(for: item), into: target, decks: decks, overlay: overlay)
        return true
    }
}
