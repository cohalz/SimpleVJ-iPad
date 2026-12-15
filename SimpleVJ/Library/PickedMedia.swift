import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// PhotosPicker で選ばれたファイルを、アプリの一時置き場にコピーしたもの。
/// 写真ライブラリが iCloud にしかない素材は、ここで取り込むときにダウンロードを済ませる。
/// （再生中にダウンロード待ちで止まらないようにするため）
enum StagingArea {
    static var directory: URL {
        FileManager.default.temporaryDirectory.appending(path: "Import", directoryHint: .isDirectory)
    }

    /// 受け取ったファイルは閉じると消えるので、自分の置き場にコピーする
    static func copy(_ received: URL) throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let ext = received.pathExtension.isEmpty ? "dat" : received.pathExtension.lowercased()
        let destination = directory.appending(path: "\(UUID().uuidString).\(ext)")
        try fileManager.copyItem(at: received, to: destination)
        return destination
    }
}

struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            PickedMovie(url: try StagingArea.copy(received.file))
        }
    }
}

struct PickedImage: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            PickedImage(url: try StagingArea.copy(received.file))
        }
    }
}
