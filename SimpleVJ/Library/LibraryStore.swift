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

    /// ID の文字列（ドラッグで渡すもの）から素材を探す
    func item(withID id: String) -> MediaItem? {
        guard let uuid = UUID(uuidString: id) else { return nil }
        return items.first { $0.id == uuid }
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

    /// ほかのアプリや画面が作った画像（一時ファイル）を、ライブラリの画像の素材として取り込む。
    /// 元のファイルは作った側が消すことがあるので、すぐに手元へ写してから取り込む
    @discardableResult
    func importImage(copyingFrom source: URL) async throws -> MediaItem {
        let ext = source.pathExtension.isEmpty ? "png" : source.pathExtension
        let staged = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).\(ext)")
        try FileManager.default.copyItem(at: source, to: staged)
        return try await add(fileAt: staged, kind: .image)
    }

    // MARK: - 削除

    func delete(_ item: MediaItem) {
        items.removeAll { $0.id == item.id }
        save()
        // 文字・ロゴの素材はファイルを持たない（ファイル名が空なので、消すとメディアのフォルダーごと消えてしまう）
        if item.kind.ownsFile, !item.fileName.isEmpty {
            try? FileManager.default.removeItem(at: url(for: item))
        }
        thumbnails.remove(id: item.id)
    }

    // MARK: - 文字の素材

    /// 文字の素材を追加する。空の文字なら追加しない。
    @discardableResult
    func addText(_ spec: TextSpec) -> MediaItem? {
        guard !spec.isEmpty else { return nil }
        let item = MediaItem(id: UUID(), kind: .text, fileName: "", addedAt: .now, text: spec)
        items.append(item)
        save()
        return item
    }

    /// 文字の素材を直す。直した後の素材を返す（見つからない・空の文字なら nil）。
    @discardableResult
    func updateText(_ id: UUID, spec: TextSpec) -> MediaItem? {
        guard !spec.isEmpty, let index = items.firstIndex(where: { $0.id == id && $0.kind == .text }) else { return nil }
        items[index].text = spec
        save()
        // 古いサムネイルを捨てて作り直させる
        thumbnails.remove(id: id)
        return items[index]
    }

    // MARK: - ロゴの素材

    /// 初回に入れたしるしのファイル。消しても次の起動で勝手に戻さないために使う
    var defaultLogoMarker: URL { directories.root.appending(path: "default-logo-added", directoryHint: .notDirectory) }

    /// ロゴの素材を追加する
    @discardableResult
    func addLogo(_ spec: LogoSpec = LogoSpec()) -> MediaItem {
        let item = MediaItem(id: UUID(), kind: .logo, fileName: "", addedAt: .now, logo: spec)
        items.append(item)
        save()
        return item
    }

    /// 初めて起動したときだけ、ロゴの素材を 1 件入れる。入れたら true
    @discardableResult
    func addDefaultLogoIfNeeded() -> Bool {
        let fileManager = FileManager.default
        guard !fileManager.fileExists(atPath: defaultLogoMarker.path(percentEncoded: false)) else { return false }
        addLogo()
        try? Data().write(to: defaultLogoMarker, options: .atomic)
        return true
    }

    /// ロゴの素材を直す。直した後の素材を返す（見つからなければ nil）
    @discardableResult
    func updateLogo(_ id: UUID, spec: LogoSpec) -> MediaItem? {
        guard let index = items.firstIndex(where: { $0.id == id && $0.kind == .logo }) else { return nil }
        items[index].logo = spec
        save()
        thumbnails.remove(id: id)
        return items[index]
    }

    // MARK: - ジェネレーターの素材

    /// 初回に入れたしるしのファイル（ロゴとは別。ロゴより後に足したので、もう使っている iPad でも 1 回だけ入る）
    var defaultGeneratorsMarker: URL { directories.root.appending(path: "default-generators-added", directoryHint: .notDirectory) }

    /// ジェネレーターの素材を追加する
    @discardableResult
    func addGenerator(_ spec: GeneratorSpec) -> MediaItem {
        let item = MediaItem(id: UUID(), kind: .generator, fileName: "", addedAt: .now, generator: spec)
        items.append(item)
        save()
        return item
    }

    /// 初めて起動したときだけ、8 種類の図柄を 1 件ずつ入れる。入れたら true
    @discardableResult
    func addDefaultGeneratorsIfNeeded() -> Bool {
        guard !FileManager.default.fileExists(atPath: defaultGeneratorsMarker.path(percentEncoded: false)) else { return false }
        for pattern in GeneratorPattern.allCases {
            items.append(MediaItem(id: UUID(), kind: .generator, fileName: "", addedAt: .now, generator: pattern.defaultSpec))
        }
        save()
        try? Data().write(to: defaultGeneratorsMarker, options: .atomic)
        return true
    }

    /// ジェネレーターの素材を直す。直した後の素材を返す（見つからなければ nil）
    @discardableResult
    func updateGenerator(_ id: UUID, spec: GeneratorSpec) -> MediaItem? {
        guard let index = items.firstIndex(where: { $0.id == id && $0.kind == .generator }) else { return nil }
        items[index].generator = spec
        save()
        thumbnails.remove(id: id)
        return items[index]
    }

    // MARK: - シーンの素材

    /// シーンの素材を追加する（範囲の外の値は収めてから保存する）
    @discardableResult
    func addScene(_ spec: SceneSpec) -> MediaItem {
        let item = MediaItem(id: UUID(), kind: .scene, fileName: "", addedAt: .now, scene: spec.normalized())
        items.append(item)
        save()
        return item
    }

    // MARK: - カメラの素材

    @discardableResult
    func addCamera(_ spec: CameraSpec) -> MediaItem {
        let item = MediaItem(id: UUID(), kind: .camera, fileName: "", addedAt: .now, camera: spec)
        items.append(item)
        save()
        return item
    }

    // MARK: - 音の波形の素材

    @discardableResult
    func addWaveform(_ spec: WaveformSpec) -> MediaItem {
        let item = MediaItem(id: UUID(), kind: .waveform, fileName: "", addedAt: .now, waveform: spec)
        items.append(item)
        save()
        return item
    }

    /// 音の波形の種類・色・感度を直す。直した後の素材を返す（見つからなければ nil）
    @discardableResult
    func updateWaveform(_ id: UUID, spec: WaveformSpec) -> MediaItem? {
        guard let index = items.firstIndex(where: { $0.id == id && $0.kind == .waveform }) else { return nil }
        items[index].waveform = spec
        save()
        thumbnails.remove(id: id)
        return items[index]
    }

    // MARK: - 名札の素材

    /// 名札を追加する。`iconFrom` の画像（ライブラリの画像など）は名札用に写して持つ
    @discardableResult
    func addNameTag(_ spec: NameTagSpec, iconFrom source: URL?) throws -> MediaItem {
        let id = UUID()
        let fileName = try source.map { try copyIcon(from: $0, for: id) } ?? ""
        let item = MediaItem(id: id, kind: .nameTag, fileName: fileName, addedAt: .now, nameTag: spec)
        items.append(item)
        save()
        return item
    }

    /// 名札を直す。アイコンを変えたら古い写しは消す。直した後の素材を返す（見つからなければ nil）
    @discardableResult
    func updateNameTag(_ id: UUID, spec: NameTagSpec, icon: NameTagIconChange) throws -> MediaItem? {
        guard let index = items.firstIndex(where: { $0.id == id && $0.kind == .nameTag }) else { return nil }
        let oldFileName = items[index].fileName
        switch icon {
        case .keep:
            break
        case .remove:
            items[index].fileName = ""
        case .copy(let source):
            items[index].fileName = try copyIcon(from: source, for: id)
        }
        items[index].nameTag = spec
        save()
        if icon != .keep, !oldFileName.isEmpty, oldFileName != items[index].fileName {
            try? FileManager.default.removeItem(at: directories.media.appending(path: oldFileName))
        }
        thumbnails.remove(id: id)
        return items[index]
    }

    /// アイコンの画像を名札用に写す。変えるたびに別の名前にして、読み込み中の古いファイルを上書きしない
    private func copyIcon(from source: URL, for id: UUID) throws -> String {
        let ext = source.pathExtension.isEmpty ? "png" : source.pathExtension.lowercased()
        let fileName = "\(id.uuidString)-icon-\(UUID().uuidString.prefix(8)).\(ext)"
        try FileManager.default.copyItem(at: source, to: directories.media.appending(path: fileName))
        return fileName
    }

    // MARK: - プログラムの素材

    @discardableResult
    func addShader(_ spec: ShaderSpec) -> MediaItem {
        let item = MediaItem(id: UUID(), kind: .shader, fileName: "", addedAt: .now, shader: spec)
        items.append(item)
        save()
        return item
    }

    /// プログラムの素材の色や名前を直す。直した後の素材を返す（見つからなければ nil）
    @discardableResult
    func updateShader(_ id: UUID, spec: ShaderSpec) -> MediaItem? {
        guard let index = items.firstIndex(where: { $0.id == id && $0.kind == .shader }) else { return nil }
        items[index].shader = spec
        save()
        thumbnails.remove(id: id)
        return items[index]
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
