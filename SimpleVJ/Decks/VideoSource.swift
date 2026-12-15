import AVFoundation
import CoreImage
import ImageIO
import os

/// 動画の素材。AVPlayer で再生し、AVPlayerItemVideoOutput からレンダースレッドがフレームを取り出す。
///
/// - 再生の操作（再生・速度・解放）は UI スレッド（MainActor）から行う
/// - `frame(at:)` はレンダースレッドから呼ばれる。AVPlayerItemVideoOutput の取り出しはスレッドセーフ
final class VideoSource: FrameSource, @unchecked Sendable {
    /// 再生速度の範囲
    static let speedRange: ClosedRange<Double> = 0.25...2.0

    private let player: AVPlayer
    private let item: AVPlayerItem
    private let output: AVPlayerItemVideoOutput
    private let orientation: CGImagePropertyOrientation
    /// 最後に取り出したフレーム。新しいフレームがまだ来ていないときはこれを返して、ちらつかせない
    private let shared = OSAllocatedUnfairLock(initialState: Shared())
    private var endObserver: (any NSObjectProtocol)?

    private struct Shared {
        var latest: CIImage?
        var released = false
        var loopCount = 0
    }

    private(set) var speed: Double = 1

    /// アプリとして再生していてほしいか（play で true、pause・release で false）。
    /// HDMI の抜き差しなどでシステムに止められたとき、これが true なら再生し直す。
    @MainActor private(set) var wantsPlaying = false
    private var rateObserver: (any NSObjectProtocol)?
    /// 止められて再生し直した回数（直近 10 秒）。何度やっても止まるときは、繰り返しすぎないように止める
    @MainActor private var recentResumes: [Date] = []
    /// 止められて再生し直した回数の合計（テスト・記録用）
    @MainActor private(set) var resumeCount = 0

    /// 動画を開いて、フレームを取り出せる状態にする（まだ再生はしない）。
    /// `maxLongSide` を超える大きさの動画は、デコードの段階で縮小させる（4K でもメモリを使いすぎない）。
    @MainActor
    static func open(url: URL, maxLongSide: CGFloat) async throws -> VideoSource {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw LoadError.noVideoTrack
        }
        let (naturalSize, transform) = try await track.load(.naturalSize, .preferredTransform)
        let outputSize = scaledSize(naturalSize, maxLongSide: maxLongSide)
        let item = AVPlayerItem(asset: asset)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int](),
            kCVPixelBufferWidthKey as String: Int(outputSize.width),
            kCVPixelBufferHeightKey as String: Int(outputSize.height),
        ])
        item.add(output)
        return VideoSource(item: item, output: output, orientation: orientation(for: transform))
    }

    @MainActor
    private init(item: AVPlayerItem, output: AVPlayerItemVideoOutput, orientation: CGImagePropertyOrientation) {
        self.item = item
        self.output = output
        self.orientation = orientation
        player = AVPlayer(playerItem: item)
        // 素材音声は既定でミュート（音量の設定は Step 8）
        player.isMuted = true
        // 最後まで来ても止めずに、通知を受けて先頭に戻す（ループ再生）
        player.actionAtItemEnd = .none
        player.preventsDisplaySleepDuringVideoPlayback = false
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.loopToStart()
            }
        }
        // HDMI を抜いて音の出力先が消えたときなど、アプリの外の都合で止められたら再生し直す
        rateObserver = NotificationCenter.default.addObserver(
            forName: AVPlayer.rateDidChangeNotification,
            object: player,
            queue: .main
        ) { [weak self] note in
            let reason = (note.userInfo?[AVPlayer.rateDidChangeReasonKey] as? AVPlayer.RateDidChangeReason)?.rawValue ?? "不明"
            MainActor.assumeIsolated {
                self?.rateDidChange(reason: reason)
            }
        }
    }

    deinit {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        if let rateObserver {
            NotificationCenter.default.removeObserver(rateObserver)
        }
    }

    // MARK: - 再生の操作（UI スレッド）

    @MainActor
    func play() {
        guard !isReleased else { return }
        wantsPlaying = true
        player.playImmediately(atRate: Float(speed))
    }

    @MainActor
    func pause() {
        wantsPlaying = false
        player.pause()
    }

    /// 再生速度が変わったとき（止められたときを含む）。再生していてほしいのに止まっていたら、再生し直す。
    @MainActor
    private func rateDidChange(reason: String) {
        guard wantsPlaying, !isReleased, player.rate == 0 else { return }
        let now = Date.now
        recentResumes = recentResumes.filter { now.timeIntervalSince($0) < 10 } + [now]
        guard recentResumes.count <= 5 else {
            DiagnosticLog.write("動画が何度も止められるので、再生し直すのをやめた: 理由=\(reason)")
            return
        }
        DiagnosticLog.write("動画が止められたので再生し直す: 理由=\(reason)")
        resumeCount += 1
        player.playImmediately(atRate: Float(speed))
    }

    /// システムに止められたときと同じ状態を作る（テスト用）。wantsPlaying は変えずにプレイヤーだけを止める
    @MainActor
    func simulateSystemPause() {
        player.pause()
    }

    /// 素材の音声。既定はミュート。
    @MainActor
    func setAudio(enabled: Bool, volume: Double) {
        player.isMuted = !enabled
        player.volume = Float(min(max(volume, 0), 1))
    }

    @MainActor
    var isMuted: Bool { player.isMuted }

    @MainActor
    var volume: Float { player.volume }

    @MainActor
    func setSpeed(_ newValue: Double) {
        speed = min(max(newValue, Self.speedRange.lowerBound), Self.speedRange.upperBound)
        if player.rate != 0 {
            player.rate = Float(speed)
        }
    }

    /// デッキから取り出すときに呼ぶ。デコーダーとフレームを手放す（取り出し忘れでメモリが増えないように）。
    @MainActor
    func release() {
        shared.withLock {
            $0.released = true
            $0.latest = nil
        }
        wantsPlaying = false
        if let rateObserver {
            NotificationCenter.default.removeObserver(rateObserver)
            self.rateObserver = nil
        }
        player.pause()
        item.remove(output)
        player.replaceCurrentItem(with: nil)
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
    }

    @MainActor
    var isPlaying: Bool { player.rate != 0 }

    @MainActor
    var playerRate: Float { player.rate }

    @MainActor
    private func loopToStart() {
        shared.withLock { $0.loopCount += 1 }
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.play()
            }
        }
    }

    // MARK: - フレームの取り出し（レンダースレッド）

    func frame(at time: TimeInterval) -> CIImage? {
        if isReleased { return nil }
        let itemTime = output.itemTime(forHostTime: CACurrentMediaTime())
        if output.hasNewPixelBuffer(forItemTime: itemTime),
           let buffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil) {
            let image = CIImage(cvPixelBuffer: buffer).oriented(orientation)
            shared.withLock { $0.latest = image }
            return image
        }
        return shared.withLock { $0.latest }
    }

    var isReleased: Bool { shared.withLock { $0.released } }
    /// 先頭に戻った回数（テスト用）
    var loopCount: Int { shared.withLock { $0.loopCount } }

    // MARK: - 計算

    enum LoadError: Error {
        case noVideoTrack
    }

    /// 長い辺が `maxLongSide` 以下になるよう縮小した大きさ（拡大はしない）。幅と高さは偶数にそろえる。
    static func scaledSize(_ size: CGSize, maxLongSide: CGFloat) -> CGSize {
        let longSide = max(size.width, size.height)
        let scale = longSide > maxLongSide && longSide > 0 ? maxLongSide / longSide : 1
        func even(_ v: CGFloat) -> CGFloat { max(2, (v * scale / 2).rounded() * 2) }
        return CGSize(width: even(size.width), height: even(size.height))
    }

    /// 動画トラックの preferredTransform から、表示するときの向きを求める（縦向きで撮った動画など）
    static func orientation(for transform: CGAffineTransform) -> CGImagePropertyOrientation {
        switch (transform.a, transform.b, transform.c, transform.d) {
        case (0, 1, -1, 0): .right
        case (0, -1, 1, 0): .left
        case (-1, 0, 0, -1): .down
        default: .up
        }
    }
}
