import CoreGraphics
import CoreImage
import Foundation

/// エフェクトの選択画面の並び。種類ごとに見出しで区切る。
enum EffectCatalog {
    struct Category: Identifiable, Sendable {
        let name: String
        let kinds: [EffectKind]
        var id: String { name }
    }

    static let categories: [Category] = [
        Category(name: "色", kinds: [.colorControls, .hueRotate, .invert, .monochrome, .twoTone, .posterize, .thermal, .xRay, .comic, .vignette]),
        Category(name: "ぼかし・光", kinds: [.blur, .zoomBlur, .motionBlur, .bloom]),
        Category(name: "形・歪み", kinds: [.pixellate, .kaleidoscope, .triangleKaleidoscope, .mirror, .twirl, .bulge, .crystallize, .halftone, .edges, .logoBounce]),
        Category(name: "グリッチ", kinds: [.rgbSplit, .blockNoise]),
        Category(name: "拍", kinds: [.bpmBump, .bpmStrobe, .bpmFlash, .bpmZoom, .quake, .tremor, .slide, .splitter, .stretch, .rotationZoom]),
    ]
}

/// エフェクトの選択画面のサムネイルを作る。
/// 開いた瞬間の 1 コマに、各エフェクトを初期値でかけた静止画にする（本番の描画と GPU を取り合わないように）。
enum EffectPreviewer {
    static let thumbnailSize = CGSize(width: 320, height: 180)

    /// サムネイルの描画にだけ使う CIContext（本番の描画とは分ける）
    private static let context = CIContext(options: [.cacheIntermediates: false, .name: "SimpleVJ.EffectPreview"])

    /// 元にするコマ（処理解像度 720p）。デッキが空のときは色の帯の見本にする。
    static func baseImage(from state: PipelineState, target: EffectTarget, hostTime: TimeInterval) -> CIImage {
        var preview = PipelineState()
        preview.resolution = .hd720
        let hasSource: Bool
        switch target {
        case .deckA:
            preview.deckA = state.deckA
            preview.crossfade = 0
            hasSource = state.deckA?.frame(at: hostTime) != nil
        case .deckB:
            preview.deckB = state.deckB
            preview.crossfade = 1
            hasSource = state.deckB?.frame(at: hostTime) != nil
        case .overlay1, .overlay2, .overlay3:
            // オーバーレイは透明な部分を残したまま返す（黒に重ねるのはエフェクトをかけたあと。
            // 先に黒へ重ねると、反転などで背景まで変わって本番と見た目が違ってしまう）
            let layer = target.overlayLayer ?? 0
            guard state.overlays.indices.contains(layer), let frame = state.overlays[layer].source?.frame(at: hostTime) else {
                return colorBars(size: preview.resolution.size)
            }
            return ImageFitting.fitted(frame, into: preview.resolution.size, mode: .fill, background: nil)
        case .master:
            // マスターに足すエフェクトは、デッキのエフェクトをかけて混ぜ、オーバーレイのレイヤーを重ねたあとにかかる
            preview.deckA = state.deckA
            preview.deckB = state.deckB
            preview.deckAEffects = state.deckAEffects
            preview.deckBEffects = state.deckBEffects
            preview.crossfade = state.effectiveCrossfade(at: hostTime)
            preview.overlays = state.overlays
            hasSource = state.deckA?.frame(at: hostTime) != nil || state.deckB?.frame(at: hostTime) != nil
                || state.overlays.contains { $0.source?.frame(at: hostTime) != nil }
        }
        guard hasSource else { return colorBars(size: preview.resolution.size) }
        return Compositor.compose(preview, time: 0)
    }

    /// 各エフェクトを初期値でかけたサムネイル
    static func thumbnails(base: CIImage, kinds: [EffectKind] = EffectKind.allCases) -> [EffectKind: CGImage] {
        var result: [EffectKind: CGImage] = [:]
        let extent = base.extent
        guard !extent.isInfinite, extent.width > 0, extent.height > 0 else { return result }
        // エフェクトは本番と同じ 720p でかけてから縮める（ぼかしの半径などの見た目を本番に合わせる）
        let scale = min(thumbnailSize.width / extent.width, thumbnailSize.height / extent.height)
        let black = CIImage(color: .black).cropped(to: extent)
        for kind in kinds {
            // 拍に合わせて動くエフェクトは、拍の頭すぐ（いちばん効いている瞬間）の見た目にする。
            // オーバーレイの透明な部分は、エフェクトをかけたあとで黒に重ねる（本番で下の映像が透けるのと同じ順番）
            let applied = kind.apply(to: base, parameters: kind.defaultParameters, context: EffectContext(beat: 0.05, time: 1.0))
                .cropped(to: extent)
                .composited(over: black)
            let small = applied
                .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let rect = CGRect(x: 0, y: 0, width: (extent.width * scale).rounded(), height: (extent.height * scale).rounded())
            if let image = context.createCGImage(small, from: rect) {
                result[kind] = image
            }
        }
        return result
    }

    /// デッキが空のときの見本。色の帯と、下に白から黒へのグラデーション。
    /// どのエフェクトをかけても違いが見えるよう、色・明るさ・形の変化が分かる絵にする。
    static func colorBars(size: CGSize) -> CIImage {
        let colors: [CIColor] = [
            CIColor(red: 1, green: 1, blue: 1),
            CIColor(red: 1, green: 1, blue: 0),
            CIColor(red: 0, green: 1, blue: 1),
            CIColor(red: 0, green: 1, blue: 0),
            CIColor(red: 1, green: 0, blue: 1),
            CIColor(red: 1, green: 0, blue: 0),
            CIColor(red: 0, green: 0, blue: 1),
        ]
        let barWidth = size.width / CGFloat(colors.count)
        let gradientHeight = size.height * 0.25
        var image = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
        for (index, color) in colors.enumerated() {
            let rect = CGRect(x: CGFloat(index) * barWidth, y: gradientHeight, width: barWidth.rounded(.up), height: size.height - gradientHeight)
            image = CIImage(color: color).cropped(to: rect).composited(over: image)
        }
        let gradient = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0),
            "inputPoint1": CIVector(x: size.width, y: 0),
            "inputColor0": CIColor(red: 1, green: 1, blue: 1),
            "inputColor1": CIColor(red: 0, green: 0, blue: 0),
        ])?.outputImage?.cropped(to: CGRect(x: 0, y: 0, width: size.width, height: gradientHeight))
        if let gradient {
            image = gradient.composited(over: image)
        }
        // 帯の幅を切り上げているので、右端のはみ出しを切り落とす
        return image.cropped(to: CGRect(origin: .zero, size: size))
    }
}
