import CoreImage
@testable import SimpleVJ

/// 色の管理をしない CIContext。入れた値がそのまま出てくるので、画素の値を比べやすい。
let rawContext = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

/// `image` の (x, y)（Core Image の座標、原点は左下）の画素を RGBA で読む
func pixel(_ image: CIImage, x: CGFloat, y: CGFloat, context: CIContext = rawContext) -> [UInt8] {
    var buffer = [UInt8](repeating: 0, count: 4)
    context.render(
        image,
        toBitmap: &buffer,
        rowBytes: 4,
        bounds: CGRect(x: x, y: y, width: 1, height: 1),
        format: .RGBA8,
        colorSpace: nil
    )
    return buffer
}

/// 画素が期待した RGB に近いか（誤差 `tolerance` まで許す）
func isClose(_ actual: [UInt8], _ expected: (r: Int, g: Int, b: Int), tolerance: Int = 3) -> Bool {
    abs(Int(actual[0]) - expected.r) <= tolerance
        && abs(Int(actual[1]) - expected.g) <= tolerance
        && abs(Int(actual[2]) - expected.b) <= tolerance
}

/// 単色の素材
struct SolidSource: FrameSource {
    let color: CIColor
    var size = CGSize(width: 640, height: 360)

    func frame(at time: TimeInterval) -> CIImage? {
        CIImage(color: color).cropped(to: CGRect(origin: .zero, size: size))
    }
}

/// まだフレームを用意できていない素材
struct EmptySource: FrameSource {
    func frame(at time: TimeInterval) -> CIImage? { nil }
}

/// 色を決まった色に置き換えるエフェクト（チェーンの順番を確かめる用）
struct ReplaceColorEffect: ImageEffect {
    let color: CIColor

    func apply(to image: CIImage) -> CIImage {
        CIImage(color: color).cropped(to: image.extent)
    }
}

/// 枠の外まで広がるエフェクト（ぼかしと同じく extent が大きくなる）
struct ExpandEffect: ImageEffect {
    func apply(to image: CIImage) -> CIImage {
        image.clampedToExtent().cropped(to: image.extent.insetBy(dx: -100, dy: -100))
    }
}
