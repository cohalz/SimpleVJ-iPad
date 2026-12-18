import AVFoundation
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// 素材のサムネイルを作る
enum ThumbnailGenerator {
    /// 長い辺の最大ピクセル数
    static let maxPixelSize: CGFloat = 320

    enum Failure: Error {
        case unreadable
    }

    static func make(url: URL, kind: MediaKind) async throws -> CGImage {
        switch kind {
        case .video: try await videoThumbnail(url: url)
        case .image: try imageThumbnail(url: url)
        case .text, .logo, .generator, .scene, .shader, .nameTag, .camera, .waveform: throw Failure.unreadable
        }
    }

    private static func videoThumbnail(url: URL) async throws -> CGImage {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
        // 先頭は黒いことが多いので、長さがあれば少し進んだ位置を使う
        let duration = (try? await asset.load(.duration))?.seconds ?? 0
        let seconds = duration.isFinite ? min(1, duration / 2) : 0
        return try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
    }

    /// 画像全体をデコードせずに縮小版を作る（大きな写真でもメモリを使わない）
    private static func imageThumbnail(url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw Failure.unreadable }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw Failure.unreadable
        }
        return image
    }
}

/// サムネイルのキャッシュ。メモリ（NSCache）とディスク（Caches/Thumbnails）の 2 段。
/// NSCache はスレッドセーフで、ディスクの読み書きもファイル単位なので、どのスレッドから使ってもよい。
final class ThumbnailCache: @unchecked Sendable {
    let directory: URL
    private let memory = NSCache<NSUUID, UIImage>()

    init(directory: URL) {
        self.directory = directory
        memory.countLimit = 300
    }

    func fileURL(for id: UUID) -> URL {
        directory.appending(path: "\(id.uuidString).jpg")
    }

    /// メモリ → ディスク → 新しく作る、の順に探す。作れなければ nil。
    func image(for item: MediaItem, mediaURL: URL) async -> UIImage? {
        let key = item.id as NSUUID
        if let cached = memory.object(forKey: key) {
            return cached
        }
        let file = fileURL(for: item.id)
        if let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
            memory.setObject(image, forKey: key)
            return image
        }
        let thumbnailSize = CGSize(width: ThumbnailGenerator.maxPixelSize, height: ThumbnailGenerator.maxPixelSize * 9 / 16)
        let made: CGImage? = if let spec = item.text {
            // 文字・ロゴの素材は設定から描く
            TextRenderer.cgImage(spec, size: thumbnailSize)
        } else if let spec = item.logo {
            LogoRenderer.cgImage(spec, size: thumbnailSize)
        } else if let spec = item.generator {
            // 動く素材は決まった時刻の絵を使う（多くは 1 秒目）
            GeneratorRenderer.cgImage(spec, size: thumbnailSize, time: spec.pattern.thumbnailTime)
        } else if let spec = item.scene {
            SceneRenderer.cgImage(spec.normalized(), size: thumbnailSize, time: 1)
        } else if let spec = item.shader {
            ShaderRenderer.cgImage(spec, size: thumbnailSize, time: 1)
        } else if let spec = item.waveform {
            WaveformThumbnail.cgImage(spec, size: thumbnailSize)
        } else if let spec = item.camera {
            CameraThumbnail.cgImage(spec, size: thumbnailSize)
        } else if let spec = item.nameTag {
            NameTagRenderer.cgImage(
                spec,
                icon: item.fileName.isEmpty ? nil : NameTagRenderer.loadIcon(url: mediaURL, maxPixelSize: ThumbnailGenerator.maxPixelSize),
                size: thumbnailSize
            )
        } else {
            try? await ThumbnailGenerator.make(url: mediaURL, kind: item.kind)
        }
        guard let cgImage = made else {
            return nil
        }
        let image = UIImage(cgImage: cgImage)
        if let data = image.jpegData(compressionQuality: 0.8) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        memory.setObject(image, forKey: key)
        return image
    }

    func remove(id: UUID) {
        memory.removeObject(forKey: id as NSUUID)
        try? FileManager.default.removeItem(at: fileURL(for: id))
    }

    /// メモリ上のサムネイルだけを捨てる（ディスクの分は残すので、次に表示するときに読み直せる）
    func purgeMemory() {
        memory.removeAllObjects()
    }

    /// メモリ上にあるか（テスト用）
    func isInMemory(id: UUID) -> Bool {
        memory.object(forKey: id as NSUUID) != nil
    }
}
