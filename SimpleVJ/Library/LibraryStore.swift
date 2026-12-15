import AVFoundation
import Foundation
import Observation
import PhotosUI
import SwiftUI
import UIKit

/// 素材ライブラリ。一覧の表示・取り込み・削除と、アプリを再起動しても残るための保存を受け持つ。
@MainActor
@Observable
final class LibraryStore {
    private(set) var items: [MediaItem]
    /// 取り込み待ち・取り込み中の件数
    private(set) var importingCount = 0
    /// 画面に知らせるエラー。表示したら nil に戻す
    var errorMessage: String?

    let directories: LibraryDirectories
    @ObservationIgnored let thumbnails: ThumbnailCache
    @ObservationIgnored private var memoryWarningObserver: (any NSObjectProtocol)?

    init(directories: LibraryDirectories = .default) {
        self.directories = directories
        do {
            try directories.prepare()
        } catch {
            errorMessage = "保存先のフォルダーを作れませんでした: \(error.localizedDescription)"
        }
        items = LibraryIndex.load(from: directories)
        thumbnails = ThumbnailCache(directory: directories.thumbnails)

        // メモリ警告を受けたら、メモリ上のサムネイルを捨てる（ディスクの分は残す）
        let cache = thumbnails
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            cache.purgeMemory()
        }
    }

    func url(for item: MediaItem) -> URL {
        directories.media.appending(path: item.fileName)
    }

    // MARK: - 取り込み

    /// PhotosPicker で選ばれた素材を順に取り込む。
    /// 一度に読み込むのを 1 件にして、大きな動画を何本も選んでもメモリが膨らまないようにする。
    func importPicked(_ pickerItems: [PhotosPickerItem]) async {
        importingCount += pickerItems.count
        var failures = 0
        for pickerItem in pickerItems {
            defer { importingCount -= 1 }
            do {
                let isVideo = pickerItem.supportedContentTypes.contains { $0.conforms(to: .movie) }
                let staged: URL? = if isVideo {
                    try await pickerItem.loadTransferable(type: PickedMovie.self)?.url
                } else {
                    try await pickerItem.loadTransferable(type: PickedImage.self)?.url
                }
                guard let staged else {
                    failures += 1
                    continue
                }
                try await add(fileAt: staged, kind: isVideo ? .video : .image)
            } catch {
                failures += 1
            }
        }
        if failures > 0 {
            errorMessage = "\(failures) 件の素材を取り込めませんでした。"
        }
    }

    /// 一時置き場のファイルをライブラリに移して登録する
    @discardableResult
    func add(fileAt stagedURL: URL, kind: MediaKind) async throws -> MediaItem {
        let id = UUID()
        let ext = stagedURL.pathExtension.isEmpty ? "dat" : stagedURL.pathExtension.lowercased()
        let fileName = "\(id.uuidString).\(ext)"
        let destination = directories.media.appending(path: fileName)
        try FileManager.default.moveItem(at: stagedURL, to: destination)

        var item = MediaItem(id: id, kind: kind, fileName: fileName, addedAt: .now)
        if kind == .video {
            item.duration = await Self.duration(of: destination)
        }
        items.append(item)
        save()
        return item
    }

    // MARK: - 削除

    func delete(_ item: MediaItem) {
        items.removeAll { $0.id == item.id }
        save()
        try? FileManager.default.removeItem(at: url(for: item))
        thumbnails.remove(id: item.id)
    }

    // MARK: - サムネイル

    func thumbnail(for item: MediaItem) async -> UIImage? {
        await thumbnails.image(for: item, mediaURL: url(for: item))
    }

    // MARK: - 内部

    private func save() {
        do {
            try LibraryIndex.save(items, to: directories)
        } catch {
            errorMessage = "ライブラリを保存できませんでした: \(error.localizedDescription)"
        }
    }

    private nonisolated static func duration(of url: URL) async -> Double? {
        let asset = AVURLAsset(url: url)
        guard let time = try? await asset.load(.duration), time.isNumeric else { return nil }
        let seconds = time.seconds
        return seconds.isFinite && seconds > 0 ? seconds : nil
    }
}
