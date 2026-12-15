import CoreImage
import ImageIO

/// 画像の素材。読み込み時に `maxLongSide` まで縮小して、そのあとは同じ画像を返し続ける。
/// （大きな写真をそのまま持つと、毎フレームの縮小処理とメモリが無駄になる）
struct StillImageSource: FrameSource {
    let image: CIImage

    static func open(url: URL, maxLongSide: CGFloat) async throws -> StillImageSource {
        // デコードは重いので UI スレッドの外で行う
        try await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                throw LoadError.unreadable
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                // 写真の向き（EXIF）を反映した状態で縮小する
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxLongSide,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw LoadError.unreadable
            }
            return StillImageSource(image: CIImage(cgImage: cgImage))
        }.value
    }

    func frame(at time: TimeInterval) -> CIImage? {
        image
    }

    enum LoadError: Error {
        case unreadable
    }
}
