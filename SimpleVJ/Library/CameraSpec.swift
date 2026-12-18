import AVFoundation
import UIKit

/// どのカメラを使うか
enum CameraChoice: Codable, Hashable, Sendable {
    case front
    case back
    /// USB-C でつないだ外付けカメラ。ID で探し、見つからないときの表示に名前を使う
    case external(id: String, name: String)

    var displayName: String {
        switch self {
        case .front: "前のカメラ"
        case .back: "後ろのカメラ"
        case .external(_, let name): name
        }
    }

    /// 前のカメラは左右を反転する（鏡のように見えるように）
    var isMirrored: Bool { self == .front }
}

/// カメラの素材の設定。ライブラリの一覧（library.json）に保存する
struct CameraSpec: Codable, Hashable, Sendable {
    var choice: CameraChoice
}

/// いまつながっているカメラ
enum CameraCatalog {
    /// 前・後ろ・外付けの順。この iPad にないカメラは含めない
    static func available() -> [CameraChoice] {
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external],
            mediaType: .video,
            position: .unspecified
        )
        var choices: [CameraChoice] = []
        if session.devices.contains(where: { $0.deviceType == .builtInWideAngleCamera && $0.position == .front }) {
            choices.append(.front)
        }
        if session.devices.contains(where: { $0.deviceType == .builtInWideAngleCamera && $0.position == .back }) {
            choices.append(.back)
        }
        for device in session.devices where device.deviceType == .external {
            choices.append(.external(id: device.uniqueID, name: device.localizedName))
        }
        return choices
    }

    /// 選んだカメラの機器。見つからなければ nil
    static func device(for choice: CameraChoice) -> AVCaptureDevice? {
        switch choice {
        case .front:
            AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        case .back:
            AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        case .external(let id, _):
            AVCaptureDevice(uniqueID: id)
        }
    }
}

/// カメラの素材のサムネイル。一覧を出すたびにカメラを起こさないよう、カメラの印と名前の絵にする
enum CameraThumbnail {
    static func cgImage(_ spec: CameraSpec, size: CGSize) -> CGImage? {
        guard size.width >= 1, size.height >= 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.12, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let symbolSize = size.height * 0.32
            let configuration = UIImage.SymbolConfiguration(pointSize: symbolSize, weight: .semibold)
            if let symbol = UIImage(systemName: "video.fill", withConfiguration: configuration)?
                .withTintColor(.white, renderingMode: .alwaysOriginal) {
                let rect = CGRect(
                    x: (size.width - symbol.size.width) / 2,
                    y: size.height * 0.42 - symbol.size.height / 2,
                    width: symbol.size.width,
                    height: symbol.size.height
                )
                symbol.draw(in: rect)
            }
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            let text = NSAttributedString(string: spec.choice.displayName, attributes: [
                .font: UIFont.systemFont(ofSize: size.height * 0.1, weight: .semibold),
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraph,
            ])
            text.draw(in: CGRect(x: 0, y: size.height * 0.66, width: size.width, height: size.height * 0.2))
        }
        return image.cgImage
    }
}
