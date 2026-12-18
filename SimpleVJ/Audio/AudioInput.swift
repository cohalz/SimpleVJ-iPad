@preconcurrency import AVFoundation
import Accelerate
import os

/// ある瞬間の音のようす。描く側（波形の素材）が毎フレーム受け取る
struct AudioSnapshot: Sendable {
    /// 解析に使うサンプルの数
    static let sampleCount = 2048
    /// 周波数のバーの本数
    static let bandCount = 48

    /// 直近の波形（-1〜1。2048 サンプル）
    var samples: [Float]
    /// 周波数のバー 48 本の大きさ（dB。30 Hz〜12 kHz を対数で分ける。低い音が先）
    var bandDecibels: [Float]
    /// キックの見つかった回数（増えたら、その間にキックがあった）
    var kickCount: Int

    static let silent = AudioSnapshot(
        samples: Array(repeating: 0, count: sampleCount),
        bandDecibels: Array(repeating: AudioAnalyzer.floorDecibels, count: bandCount),
        kickCount: 0
    )

    /// バーの高さ（0〜1）。`gain` 倍した音として、-60〜0 dB を 0〜1 にする
    func bands(gain: Float) -> [Float] {
        let boost = 20 * log10(max(gain, 0.0001))
        return bandDecibels.map { min(max(($0 + boost + 60) / 60, 0), 1) }
    }

    /// 低音（下から 8 本）のいちばん高いバー（0〜1）
    func bass(gain: Float) -> Float {
        bands(gain: gain).prefix(8).max() ?? 0
    }
}

/// マイクの音から、波形・周波数のバー・キックを求める。音の受け取りのスレッドから呼ぶ
final class AudioAnalyzer: @unchecked Sendable {
    /// 音がないときのバーの大きさ（dB）
    static let floorDecibels: Float = -120
    /// キックとみなす低音の増え方（dB）と、続けて数えない間隔（秒）
    static let kickJumpDecibels: Float = 7
    static let kickMinimumInterval: Double = 0.25
    /// これより小さい低音はキックにしない（dB）
    static let kickFloorDecibels: Float = -45

    private let n = AudioSnapshot.sampleCount
    private let log2n = vDSP_Length(11)
    private let setup: FFTSetup
    private var window: [Float]
    /// 窓の平均（FFT の結果を振幅に直すのに使う）
    private let windowMean: Float
    private var buffer: [Float]
    private var processedSamples = 0
    private var lastLowDecibels: Float = floorDecibels
    private var lastKickTime = -Double.infinity
    private var kickCount = 0

    init() {
        setup = vDSP_create_fftsetup(vDSP_Length(11), FFTRadix(kFFTRadix2))!
        window = [Float](repeating: 0, count: AudioSnapshot.sampleCount)
        vDSP_hann_window(&window, vDSP_Length(AudioSnapshot.sampleCount), Int32(vDSP_HANN_NORM))
        windowMean = vDSP.mean(window)
        buffer = [Float](repeating: 0, count: AudioSnapshot.sampleCount)
    }

    deinit {
        vDSP_destroy_fftsetup(setup)
    }

    /// 新しいサンプルを足し、直近 2048 サンプルで解析した結果を返す
    func process(_ samples: [Float], sampleRate: Double) -> AudioSnapshot {
        if samples.count >= n {
            buffer = Array(samples.suffix(n))
        } else {
            buffer.removeFirst(samples.count)
            buffer.append(contentsOf: samples)
        }
        processedSamples += samples.count
        let decibels = Self.bandDecibels(magnitudes(buffer), sampleRate: sampleRate)

        // 低音が急に強くなったらキック（0.25 秒以内の続けての反応は 1 回にまとめる）
        let now = Double(processedSamples) / sampleRate
        let low = decibels.prefix(8).max() ?? Self.floorDecibels
        if low - lastLowDecibels > Self.kickJumpDecibels, low > Self.kickFloorDecibels, now - lastKickTime > Self.kickMinimumInterval {
            kickCount += 1
            lastKickTime = now
        }
        lastLowDecibels = low
        return AudioSnapshot(samples: buffer, bandDecibels: decibels, kickCount: kickCount)
    }

    /// 窓をかけて FFT し、周波数ごとの大きさ（振幅 A の正弦波でおよそ A）を返す。長さは n / 2
    private func magnitudes(_ samples: [Float]) -> [Float] {
        var windowed = [Float](repeating: 0, count: n)
        vDSP_vmul(samples, 1, window, 1, &windowed, 1, vDSP_Length(n))
        var real = [Float](repeating: 0, count: n / 2)
        var imaginary = [Float](repeating: 0, count: n / 2)
        var result = [Float](repeating: 0, count: n / 2)
        real.withUnsafeMutableBufferPointer { realPointer in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPointer in
                var split = DSPSplitComplex(realp: realPointer.baseAddress!, imagp: imaginaryPointer.baseAddress!)
                windowed.withUnsafeBufferPointer { input in
                    input.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(n / 2))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &result, 1, vDSP_Length(n / 2))
            }
        }
        // 0 番目は直流とナイキストが詰められているので使わない
        result[0] = 0
        // vDSP の FFT は 2 倍の大きさで返すので、n × 窓の平均で割ると、振幅 A の正弦波でおよそ A になる
        var scale = 1 / (Float(n) * windowMean)
        vDSP_vsmul(result, 1, &scale, &result, 1, vDSP_Length(n / 2))
        return result
    }

    /// 30 Hz〜12 kHz を対数で 48 本に分け、それぞれのいちばん大きい値を dB にする
    static func bandDecibels(_ magnitudes: [Float], sampleRate: Double) -> [Float] {
        let n = magnitudes.count * 2
        let minF = 30.0, maxF = 12000.0
        let count = AudioSnapshot.bandCount
        return (0..<count).map { band in
            let f0 = minF * pow(maxF / minF, Double(band) / Double(count))
            let f1 = minF * pow(maxF / minF, Double(band + 1) / Double(count))
            let i0 = max(1, Int((f0 / sampleRate * Double(n)).rounded(.down)))
            let i1 = max(i0 + 1, Int((f1 / sampleRate * Double(n)).rounded(.up)))
            var peak: Float = 0
            for i in i0..<min(i1, magnitudes.count) { peak = max(peak, magnitudes[i]) }
            return max(20 * log10(peak + 1e-6), floorDecibels)
        }
    }
}

/// マイクの受け取りの仕組み（テストでは偽物に差し替える）
protocol AudioCapturing: AnyObject, Sendable {
    /// マイクの音を受け取り始める。届いたサンプル（1 チャンネル）を `onSamples` で渡す
    func start(onSamples: @escaping @Sendable ([Float], Double) -> Void) throws
    func stop()
}

enum AudioInputError: LocalizedError, Equatable {
    case denied
    case unavailable

    var errorDescription: String? {
        switch self {
        case .denied: "マイクを使えません。設定アプリの「SimpleVJ」でマイクを許可してください。"
        case .unavailable: "マイクの音を受け取れませんでした。"
        }
    }
}

/// マイクの音を 1 か所で受け取り、解析した結果を波形の素材に配る。
/// 波形の素材が 1 つでも読み込まれている間だけマイクを使い、なくなったら止める
final class AudioInput: @unchecked Sendable {
    static let shared = AudioInput(capture: AVAudioCapture())

    private struct State {
        var users = 0
        var running = false
        var suspended = false
        var latest = AudioSnapshot.silent
    }

    private let capture: any AudioCapturing
    private let analyzer = AudioAnalyzer()
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let captureLock = NSLock()

    init(capture: any AudioCapturing) {
        self.capture = capture
    }

    /// マイクを使う予約。参照がなくなると予約を外す
    func reserve() throws -> AudioReservation {
        state.withLock { $0.users += 1 }
        do {
            try reconcile()
        } catch {
            state.withLock { $0.users -= 1 }
            throw error
        }
        return AudioReservation(input: self)
    }

    fileprivate func release() {
        state.withLock { $0.users -= 1 }
        try? reconcile()
    }

    /// いちばん新しい解析の結果。マイクを使っていないときは無音
    var latest: AudioSnapshot {
        state.withLock { $0.latest }
    }

    var isRunning: Bool {
        state.withLock { $0.running }
    }

    func suspend() {
        state.withLock { $0.suspended = true }
        try? reconcile()
    }

    func resume() {
        state.withLock { $0.suspended = false }
        try? reconcile()
    }

    /// テスト用: 音を届いたことにする
    func receive(_ samples: [Float], sampleRate: Double) {
        let snapshot = analyzer.process(samples, sampleRate: sampleRate)
        state.withLock { $0.latest = snapshot }
    }

    private func reconcile() throws {
        captureLock.lock()
        defer { captureLock.unlock() }
        let (wanted, running) = state.withLock { ($0.users > 0 && !$0.suspended, $0.running) }
        guard wanted != running else { return }
        if wanted {
            try capture.start { [weak self] samples, rate in
                self?.receive(samples, sampleRate: rate)
            }
            state.withLock { $0.running = true }
        } else {
            capture.stop()
            state.withLock {
                $0.running = false
                $0.latest = .silent
            }
        }
    }
}

final class AudioReservation: Sendable {
    private let input: AudioInput

    fileprivate init(input: AudioInput) {
        self.input = input
    }

    deinit {
        input.release()
    }
}

/// 音の出し方の設定
enum AudioSessionSetup {
    /// 再生だけ（ふだん）。消音スイッチが入っていても素材音声を出し、他のアプリの音とは混ぜる
    static func playback() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    /// 録音しながら再生（マイクを使う間）。デッキの動画の音は出し続ける
    static func playAndRecord() throws {
        try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
        try AVAudioSession.sharedInstance().setActive(true)
    }
}

/// AVAudioEngine でマイクの音を受け取る
final class AVAudioCapture: AudioCapturing, @unchecked Sendable {
    private let engine = AVAudioEngine()

    func start(onSamples: @escaping @Sendable ([Float], Double) -> Void) throws {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: break
        case .undetermined: throw AudioInputError.denied // 許可は読み込む前に聞く（WaveformSource.open）
        default: throw AudioInputError.denied
        }
        do {
            try AudioSessionSetup.playAndRecord()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw AudioInputError.unavailable }
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                guard let channel = buffer.floatChannelData?[0] else { return }
                let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
                onSamples(samples, format.sampleRate)
            }
            engine.prepare()
            try engine.start()
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            AudioSessionSetup.playback()
            throw (error as? AudioInputError) ?? AudioInputError.unavailable
        }
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        AudioSessionSetup.playback()
    }

    /// マイクを使う許可を確かめる（まだなら聞く）
    static func requestPermission() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: true
        case .undetermined: await AVAudioApplication.requestRecordPermission()
        default: false
        }
    }
}
