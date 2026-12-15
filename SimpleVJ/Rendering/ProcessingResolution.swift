import CoreGraphics

/// 合成処理の解像度。素材はすべてこの大きさに縮小してから処理する。
/// 上限を固定しておくことで、4K などの重い素材でもメモリと GPU 負荷が一定に収まる。
enum ProcessingResolution: String, CaseIterable, Sendable {
    case hd720
    case hd1080

    var size: CGSize {
        switch self {
        case .hd720: CGSize(width: 1280, height: 720)
        case .hd1080: CGSize(width: 1920, height: 1080)
        }
    }

    var canvas: CGRect {
        CGRect(origin: .zero, size: size)
    }
}
