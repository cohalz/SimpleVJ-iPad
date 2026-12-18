import CoreGraphics
import CoreImage
import Foundation
import os
import UIKit

/// 波形の種類（見本ページ samples/audio-waveform-samples.html の 1〜6）
enum WaveformStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    // 保存した素材が読めなくならないよう、既存の case 名（rawValue）は変えない
    case scope
    case bars
    case mirror
    case radial
    case ridges
    case rings

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .scope: "線の波形"
        case .bars: "周波数のバー"
        case .mirror: "上下に伸びるバー"
        case .radial: "円の波形"
        case .ridges: "山なみ"
        case .rings: "広がるリング"
        }
    }

    var systemImage: String {
        switch self {
        case .scope: "waveform.path"
        case .bars: "chart.bar.fill"
        case .mirror: "waveform"
        case .radial: "circle.dashed"
        case .ridges: "mountain.2"
        case .rings: "dot.radiowaves.left.and.right"
        }
    }
}

/// 波形の色
enum WaveformColor: String, Codable, CaseIterable, Identifiable, Sendable {
    case pink
    case cyan
    case white
    /// 位置や時間で色相が変わる
    case rainbow

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pink: "ピンク"
        case .cyan: "シアン"
        case .white: "白"
        case .rainbow: "虹"
        }
    }

    /// `position`（0〜1）は虹のときの位置
    func cgColor(position: Double, alpha: CGFloat = 1) -> CGColor {
        switch self {
        case .pink: UIColor(red: 1, green: 60 / 255, blue: 170 / 255, alpha: alpha).cgColor
        case .cyan: UIColor(red: 0, green: 230 / 255, blue: 1, alpha: alpha).cgColor
        case .white: UIColor(white: 1, alpha: alpha).cgColor
        case .rainbow:
            UIColor(hue: CGFloat((position * 300 / 360).truncatingRemainder(dividingBy: 1)), saturation: 1, brightness: 1, alpha: alpha).cgColor
        }
    }
}

/// 音の波形の素材の設定。ライブラリの一覧（library.json）に保存する
struct WaveformSpec: Codable, Hashable, Sendable {
    static let sensitivityRange: ClosedRange<Double> = 0.25...4

    var style: WaveformStyle
    var color: WaveformColor = .pink
    /// 感度（音を何倍にして描くか）
    var sensitivity: Double = 1 {
        didSet { sensitivity = Self.clampSensitivity(sensitivity) }
    }

    init(style: WaveformStyle, color: WaveformColor = .pink, sensitivity: Double = 1) {
        self.style = style
        self.color = color
        self.sensitivity = Self.clampSensitivity(sensitivity)
    }

    static func clampSensitivity(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(max(value, sensitivityRange.lowerBound), sensitivityRange.upperBound)
    }
}

/// 波形を描く。前のフレームの残像や、少し前の波形を覚えておくので、素材ごとに 1 つ持つ。
/// 描く先のビットマップを使い回し、複数のスレッドから呼ばれても 1 つずつ描く
final class WaveformRenderer: @unchecked Sendable {
    let spec: WaveformSpec
    let size: CGSize

    private struct Ring {
        var radius: CGFloat
        var life: CGFloat
        var hue: Double
    }

    private struct State {
        var lastTime: TimeInterval?
        var lastImage: CGImage?
        var bass: Float = 0
        var peaks = [Float](repeating: 0, count: AudioSnapshot.bandCount)
        var history: [[Float]] = []
        var lastRowTime: TimeInterval = -1
        var rings: [Ring] = []
        var lastKickCount: Int?
    }

    private let context: CGContext
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let drawLock = NSLock()

    init?(spec: WaveformSpec, size: CGSize) {
        let width = max(Int(size.width.rounded()), 1)
        let height = max(Int(size.height.rounded()), 1)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        // 見本と同じく、左上を原点・下向きを +y にして描く
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        self.spec = spec
        self.size = CGSize(width: width, height: height)
        self.context = context
    }

    /// `time` のフレームを描く。同じ時刻で何度呼ばれても、描くのは 1 回だけ
    func image(audio: AudioSnapshot, time: TimeInterval) -> CGImage? {
        drawLock.lock()
        defer { drawLock.unlock() }
        if let cached = state.withLock({ $0.lastTime == time ? $0.lastImage : nil }) { return cached }
        let previous = state.withLock { $0.lastTime }
        // 前のフレームからの秒数（60 fps で 1 フレーム分を 1 とする）
        let steps = CGFloat(min(max((time - (previous ?? time - 1.0 / 60)) * 60, 0), 6))
        draw(audio: audio, time: time, steps: steps)
        let image = context.makeImage()
        state.withLock {
            $0.lastTime = time
            $0.lastImage = image
        }
        return image
    }

    // MARK: - 描き方

    private var width: CGFloat { size.width }
    private var height: CGFloat { size.height }
    /// 見本（960 px 幅）と同じ見た目にするための倍率
    private var unit: CGFloat { width / 960 }

    private func draw(audio: AudioSnapshot, time: TimeInterval, steps: CGFloat) {
        let gain = Float(spec.sensitivity)
        let bands = audio.bands(gain: gain)
        let samples = audio.samples.map { min(max($0 * gain, -1), 1) }
        let low = bands.prefix(8).max() ?? 0
        let bass = state.withLock { state -> Float in
            state.bass = max(low, state.bass * pow(0.85, Float(steps)))
            return state.bass
        }
        switch spec.style {
        case .scope: drawScope(samples)
        case .bars: drawBars(bands, steps: steps)
        case .mirror: drawMirror(bands)
        case .radial: drawRadial(samples, bass: bass, time: time, steps: steps)
        case .ridges: drawRidges(samples, time: time)
        case .rings: drawRings(audio: audio, bands: bands, bass: bass, time: time, steps: steps)
        }
    }

    private func clear() {
        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
    }

    /// 前のフレームを少し暗くして、残像にする
    private func fade(_ alpha: CGFloat, steps: CGFloat) {
        let amount = 1 - pow(1 - alpha, max(steps, 0.1))
        context.setFillColor(UIColor(white: 0, alpha: amount).cgColor)
        context.fill(CGRect(origin: .zero, size: size))
    }

    /// 太さと濃さを変えて 3 回重ねて描き、光っているように見せる
    private func glowLine(_ points: [CGPoint], width lineWidth: CGFloat, position: Double, alpha: CGFloat = 1) {
        guard points.count > 1 else { return }
        context.setLineJoin(.round)
        context.setLineCap(.round)
        for (scale, strength) in [(4.0, 0.15), (2.0, 0.35), (1.0, 1.0)] as [(CGFloat, CGFloat)] {
            context.setStrokeColor(spec.color.cgColor(position: position, alpha: strength * alpha))
            context.setLineWidth(lineWidth * scale)
            context.beginPath()
            context.addLines(between: points)
            context.strokePath()
        }
    }

    private func sample(_ samples: [Float], at fraction: Double) -> CGFloat {
        guard !samples.isEmpty else { return 0 }
        let index = min(max(Int(fraction * Double(samples.count)), 0), samples.count - 1)
        return CGFloat(samples[index])
    }

    private func drawScope(_ samples: [Float]) {
        clear()
        let count = 512
        let points = (0..<count).map { i in
            CGPoint(x: CGFloat(i) / CGFloat(count - 1) * width, y: height / 2 - sample(samples, at: Double(i) / Double(count)) * height * 0.4)
        }
        glowLine(points, width: 3 * unit, position: 0.5)
    }

    private func drawBars(_ bands: [Float], steps: CGFloat) {
        clear()
        let count = bands.count
        let peaks = state.withLock { state -> [Float] in
            for i in 0..<count { state.peaks[i] = max(bands[i], state.peaks[i] - 0.01 * Float(steps)) }
            return state.peaks
        }
        let gap = 4 * unit
        let barWidth = (width - gap * CGFloat(count + 1)) / CGFloat(count)
        for i in 0..<count {
            let x = gap + CGFloat(i) * (barWidth + gap)
            let barHeight = CGFloat(bands[i]) * height * 0.85
            let position = Double(i) / Double(count)
            context.setFillColor(spec.color.cgColor(position: position))
            context.fill(CGRect(x: x, y: height - barHeight, width: barWidth, height: barHeight))
            context.setFillColor(spec.color.cgColor(position: position, alpha: 0.8))
            context.fill(CGRect(x: x, y: height - CGFloat(peaks[i]) * height * 0.85 - 4 * unit, width: barWidth, height: 3 * unit))
        }
    }

    private func drawMirror(_ bands: [Float]) {
        clear()
        let count = bands.count
        let gap = 3 * unit
        let barWidth = (width / 2 - gap * CGFloat(count)) / CGFloat(count)
        for i in 0..<count {
            let barHeight = CGFloat(bands[i]) * height * 0.45
            context.setFillColor(spec.color.cgColor(position: Double(i) / Double(count)))
            for side in [-1.0, 1.0] as [CGFloat] {
                let offset = CGFloat(i) * (barWidth + gap) + gap / 2
                let x = side < 0 ? width / 2 - offset - barWidth : width / 2 + offset
                context.fill(CGRect(x: x, y: height / 2 - barHeight, width: barWidth, height: barHeight * 2))
            }
        }
    }

    private func drawRadial(_ samples: [Float], bass: Float, time: TimeInterval, steps: CGFloat) {
        fade(0.35, steps: steps)
        let radius = height * (0.22 + CGFloat(bass) * 0.12)
        let count = 360
        let points = (0...count).map { i -> CGPoint in
            let value = sample(samples, at: Double(i % count) / Double(count))
            let angle = Double(i) / Double(count) * .pi * 2 - .pi / 2
            let r = radius + value * height * 0.12
            return CGPoint(x: width / 2 + CGFloat(cos(angle)) * r, y: height / 2 + CGFloat(sin(angle)) * r)
        }
        glowLine(points, width: 3 * unit, position: (time * 0.1).truncatingRemainder(dividingBy: 1))
    }

    private func drawRidges(_ samples: [Float], time: TimeInterval) {
        clear()
        let columns = 96
        let maxRows = 28
        // 1 秒に 20 本ずつ、新しい波形を手前に足す
        let history = state.withLock { state -> [[Float]] in
            if time - state.lastRowTime >= 0.05 || time < state.lastRowTime {
                let row = (0..<columns).map { Float(sample(samples, at: Double($0) / Double(columns))) }
                state.history.insert(row, at: 0)
                if state.history.count > maxRows { state.history.removeLast() }
                state.lastRowTime = time
            }
            return state.history
        }
        // 奥（古い）から手前（新しい）へ描く。下を黒で塗って、手前の山が奥を隠す
        for k in stride(from: history.count - 1, through: 0, by: -1) {
            let row = history[k]
            let baseY = height * 0.82 - CGFloat(k) * height * 0.024
            let inset = width * 0.12 + CGFloat(k) * width * 0.006
            let points = row.enumerated().map { i, value -> CGPoint in
                let fraction = Double(i) / Double(row.count - 1)
                let centerWeight = CGFloat(exp(-pow((fraction - 0.5) * 3.2, 2)))
                return CGPoint(x: inset + CGFloat(fraction) * (width - inset * 2), y: baseY - CGFloat(abs(value)) * height * 0.22 * centerWeight)
            }
            guard let first = points.first, let last = points.last else { continue }
            context.setFillColor(UIColor.black.cgColor)
            context.beginPath()
            context.addLines(between: points)
            context.addLine(to: CGPoint(x: last.x, y: height))
            context.addLine(to: CGPoint(x: first.x, y: height))
            context.closePath()
            context.fillPath()
            context.setStrokeColor(spec.color.cgColor(position: Double(k) / Double(maxRows), alpha: 1 - CGFloat(k) / 32))
            context.setLineWidth(2 * unit)
            context.beginPath()
            context.addLines(between: points)
            context.strokePath()
        }
    }

    private func drawRings(audio: AudioSnapshot, bands: [Float], bass: Float, time: TimeInterval, steps: CGFloat) {
        fade(0.3, steps: steps)
        let high = bands.suffix(18).reduce(0, +) / 18
        let rings = state.withLock { state -> [Ring] in
            // キックが見つかるたびに、真ん中から輪を出す（最初のフレームは数えない）
            if let last = state.lastKickCount, audio.kickCount > last {
                state.rings.append(Ring(radius: height * 0.05, life: 1, hue: (time * 0.15).truncatingRemainder(dividingBy: 1)))
            }
            state.lastKickCount = audio.kickCount
            for i in state.rings.indices {
                state.rings[i].radius += (height * 0.012 + state.rings[i].radius * 0.02) * steps
                state.rings[i].life -= 0.012 * steps
            }
            state.rings.removeAll { $0.life <= 0 || $0.radius > max(width, height) }
            return state.rings
        }
        for ring in rings {
            let points = (0...120).map { i -> CGPoint in
                let angle = Double(i) / 120 * .pi * 2
                let wobble = CGFloat(sin(angle * 12 + time * 8)) * CGFloat(high) * height * 0.03
                let r = ring.radius + wobble
                return CGPoint(x: width / 2 + CGFloat(cos(angle)) * r, y: height / 2 + CGFloat(sin(angle)) * r)
            }
            glowLine(points, width: 3 * unit, position: ring.hue, alpha: max(ring.life, 0))
        }
        // 真ん中の点は低音で脈打つ
        let dot = height * 0.03 + CGFloat(bass) * height * 0.06
        context.setFillColor(spec.color.cgColor(position: 0.5))
        context.fillEllipse(in: CGRect(x: width / 2 - dot, y: height / 2 - dot, width: dot * 2, height: dot * 2))
    }
}

/// サムネイルや、マイクを使えないときの見本の音（120 BPM のキック・ベース・メロディ）
enum SyntheticAudio {
    /// `time` 秒から 2048 サンプル分の音を作る（毎回同じ音になる）
    static func samples(at time: TimeInterval, sampleRate: Double = 48000) -> [Float] {
        let beatLength = 0.5
        return (0..<AudioSnapshot.sampleCount).map { i in
            let t = time + Double(i) / sampleRate
            let beatPosition = t.truncatingRemainder(dividingBy: beatLength)
            let beat = Int(t / beatLength)
            let kick = sin(2 * .pi * (45 + 120 * exp(-beatPosition * 30)) * beatPosition) * exp(-beatPosition * 14)
            let offPosition = (t + beatLength / 2).truncatingRemainder(dividingBy: beatLength)
            let bassNote = [55.0, 55, 65.4, 49][beat % 4]
            let bass = (sin(2 * .pi * bassNote * t) >= 0 ? 1.0 : -1.0) * 0.25 * exp(-offPosition * 6)
            let melodyNote = [440.0, 523, 587, 659, 587, 523, 494, 392][Int(t) % 8]
            let melody = sin(2 * .pi * melodyNote * t) * 0.12 + sin(2 * .pi * melodyNote * 2 * t) * 0.05
            return Float(min(max(kick * 0.8 + bass + melody, -1), 1))
        }
    }

    /// `time` までの音を解析した結果（キックの回数は 0.5 秒ごとに 1 つ増やす）
    static func snapshot(at time: TimeInterval) -> AudioSnapshot {
        let analyzer = AudioAnalyzer()
        var snapshot = analyzer.process(samples(at: time), sampleRate: 48000)
        snapshot.kickCount = Int(max(time, 0) / 0.5)
        return snapshot
    }
}

/// デッキやレイヤーに入れた音の波形。マイクの音を毎フレーム描く
final class WaveformSource: FrameSource, Sendable {
    private let renderer: WaveformRenderer
    private let reservation: AudioReservation?
    private let input: AudioInput?
    private let transparent: Bool
    private let outputSize: CGSize

    init(renderer: WaveformRenderer, input: AudioInput?, reservation: AudioReservation?, outputSize: CGSize, transparent: Bool) {
        self.renderer = renderer
        self.input = input
        self.reservation = reservation
        self.outputSize = outputSize
        self.transparent = transparent
    }

    /// マイクを使う許可を確かめてから（まだなら聞いてから）、マイクを使う予約をする。
    /// 描く大きさは処理解像度の半分にして、拡大して出す
    static func open(_ spec: WaveformSpec, maxLongSide: CGFloat, transparent: Bool = false, input: AudioInput = .shared) async throws -> WaveformSource {
        guard await AVAudioCapture.requestPermission() else { throw AudioInputError.denied }
        return try open(spec, maxLongSide: maxLongSide, transparent: transparent, inputWithoutPermissionCheck: input)
    }

    /// 許可を確かめずに予約する（テスト用）
    static func open(_ spec: WaveformSpec, maxLongSide: CGFloat, transparent: Bool = false, inputWithoutPermissionCheck input: AudioInput) throws -> WaveformSource {
        let outputSize = CGSize(width: maxLongSide.rounded(), height: (maxLongSide * 9 / 16).rounded())
        guard let renderer = WaveformRenderer(spec: spec, size: CGSize(width: outputSize.width / 2, height: outputSize.height / 2)) else {
            throw AudioInputError.unavailable
        }
        let reservation = try input.reserve()
        return WaveformSource(renderer: renderer, input: input, reservation: reservation, outputSize: outputSize, transparent: transparent)
    }

    func frame(at time: TimeInterval) -> CIImage? {
        guard let cgImage = renderer.image(audio: input?.latest ?? .silent, time: time) else { return nil }
        let rect = CGRect(origin: .zero, size: outputSize)
        let scaled = CIImage(cgImage: cgImage)
            .transformed(by: CGAffineTransform(scaleX: outputSize.width / CGFloat(cgImage.width), y: outputSize.height / CGFloat(cgImage.height)))
            .cropped(to: rect)
        return transparent ? GeneratorRenderer.blackToClear(scaled).cropped(to: rect) : scaled
    }
}

enum WaveformSourceError: Error {
    case missingSpec
}

/// サムネイルを描く（見本の音で、1.6 秒目まで動かした絵）
enum WaveformThumbnail {
    static func cgImage(_ spec: WaveformSpec, size: CGSize) -> CGImage? {
        guard let renderer = WaveformRenderer(spec: spec, size: size) else { return nil }
        var image: CGImage?
        // 残像や山なみが溜まるよう、少しずつ時間を進めて描く
        for step in 0...24 {
            let time = 1.0 + Double(step) / 40
            image = renderer.image(audio: SyntheticAudio.snapshot(at: time), time: time)
        }
        return image
    }
}
