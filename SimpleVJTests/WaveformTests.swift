import CoreImage
import Foundation
import os
import Testing
@testable import SimpleVJ

/// マイクの偽物。始めた・止めた回数を数える
private final class FakeAudioCapture: AudioCapturing, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: (starts: 0, stops: 0))
    var fails = false
    var starts: Int { lock.withLock { $0.starts } }
    var stops: Int { lock.withLock { $0.stops } }

    func start(onSamples: @escaping @Sendable ([Float], Double) -> Void) throws {
        if fails { throw AudioInputError.denied }
        lock.withLock { $0.starts += 1 }
    }

    func stop() {
        lock.withLock { $0.stops += 1 }
    }
}

private func sine(_ frequency: Double, amplitude: Float = 0.5, count: Int = AudioSnapshot.sampleCount, rate: Double = 48000, offset: Int = 0) -> [Float] {
    (0..<count).map { amplitude * Float(sin(2 * .pi * frequency * Double($0 + offset) / rate)) }
}

struct AudioAnalyzerTests {
    @Test("決まった周波数の音を入れると、その周波数のバーがいちばん高くなる", arguments: [60.0, 440.0, 3000.0])
    func peakBand(frequency: Double) {
        let snapshot = AudioAnalyzer().process(sine(frequency), sampleRate: 48000)
        let bands = snapshot.bands(gain: 1)
        let peak = bands.indices.max { bands[$0] < bands[$1] }!
        // 30 Hz〜12 kHz を対数で 48 本に分けたときの、その周波数のバーの番号
        let expected = Int((log(frequency / 30) / log(12000.0 / 30) * 48).rounded(.down))
        #expect(abs(peak - expected) <= 1, "peak \(peak) expected \(expected)")
        #expect(abs(snapshot.bandDecibels[peak] - 20 * log10(0.5)) < 3, "振幅 0.5 の音はおよそ -6 dB: \(snapshot.bandDecibels[peak])")
    }

    @Test("無音ならバーはすべて 0、感度を上げると高くなる")
    func silenceAndGain() {
        let silent = AudioAnalyzer().process([Float](repeating: 0, count: 2048), sampleRate: 48000)
        #expect(silent.bands(gain: 4).allSatisfy { $0 == 0 })
        let quiet = AudioAnalyzer().process(sine(440, amplitude: 0.01), sampleRate: 48000)
        let peak = quiet.bands(gain: 1).max()!
        #expect(quiet.bands(gain: 4).max()! > peak + 0.15, "4 倍で約 12 dB 上がる")
        #expect(quiet.bands(gain: 0.25).max()! < peak)
    }

    @Test("0.5 秒ごとの低音で、1 秒に 2 回キックを見つける")
    func kickDetection() {
        let analyzer = AudioAnalyzer()
        let rate = 48000.0
        var last = AudioSnapshot.silent
        // 3.9 秒分（拍の頭は 0, 0.5, …, 3.5 秒の 8 回）を 1024 サンプルずつ流す。各拍の頭 0.1 秒だけ 50 Hz の音
        let total = Int(3.9 * rate)
        var position = 0
        while position < total {
            let chunk = (0..<1024).map { i -> Float in
                let t = Double(position + i) / rate
                return t.truncatingRemainder(dividingBy: 0.5) < 0.1 ? Float(0.8 * sin(2 * .pi * 50 * t)) : 0
            }
            last = analyzer.process(chunk, sampleRate: rate)
            position += 1024
        }
        #expect(last.kickCount == 8, "キックの数: \(last.kickCount)")
    }

    @Test("短いかたまりで届いても、直近 2048 サンプルを使う")
    func rollingBuffer() {
        let analyzer = AudioAnalyzer()
        _ = analyzer.process([Float](repeating: 0.3, count: 3000), sampleRate: 48000)
        let snapshot = analyzer.process([Float](repeating: -0.2, count: 100), sampleRate: 48000)
        #expect(snapshot.samples.count == 2048)
        #expect(snapshot.samples.first == 0.3)
        #expect(snapshot.samples.last == -0.2)
    }
}

struct AudioInputTests {
    @Test("波形の素材が 2 つあってもマイクは 1 つ。1 つ外しても止めず、全部外すと止める")
    func sharesMicrophone() throws {
        let capture = FakeAudioCapture()
        let input = AudioInput(capture: capture)
        var a: WaveformSource? = try WaveformSource.open(WaveformSpec(style: .bars), maxLongSide: 640, inputWithoutPermissionCheck: input)
        var b: WaveformSource? = try WaveformSource.open(WaveformSpec(style: .scope), maxLongSide: 640, inputWithoutPermissionCheck: input)
        #expect(capture.starts == 1)
        #expect(input.isRunning)
        a = nil
        #expect(capture.stops == 0)
        b = nil
        #expect(capture.stops == 1)
        #expect(!input.isRunning)
        _ = (a, b)
    }

    @Test("マイクを使えないときは分かるエラーを出し、予約を残さない")
    func denied() {
        let capture = FakeAudioCapture()
        capture.fails = true
        let input = AudioInput(capture: capture)
        #expect(throws: AudioInputError.denied) {
            try WaveformSource.open(WaveformSpec(style: .bars), maxLongSide: 640, inputWithoutPermissionCheck: input)
        }
        capture.fails = false
        _ = try? input.reserve()
        #expect(capture.starts == 1, "失敗した予約は数えていない")
    }

    @Test("アプリが裏に回るとマイクを止め、戻ると使い直す")
    func suspendAndResume() throws {
        let capture = FakeAudioCapture()
        let input = AudioInput(capture: capture)
        let reservation = try input.reserve()
        input.suspend()
        #expect(capture.stops == 1)
        #expect(!input.isRunning)
        input.resume()
        #expect(capture.starts == 2)
        _ = reservation
    }

    @Test("届いた音を解析して、描く側に渡す")
    func receives() throws {
        let input = AudioInput(capture: FakeAudioCapture())
        input.receive(sine(440), sampleRate: 48000)
        #expect(input.latest.bands(gain: 1).max()! > 0.5)
    }
}

struct WaveformRenderTests {
    private func brightPixels(_ image: CGImage) -> Int {
        let ci = CIImage(cgImage: image)
        var count = 0
        for y in stride(from: 2, to: image.height, by: 6) {
            for x in stride(from: 2, to: image.width, by: 6) where pixel(ci, x: CGFloat(x), y: CGFloat(y)).prefix(3).contains(where: { $0 > 60 }) {
                count += 1
            }
        }
        return count
    }

    @Test("6 種類とも、音があれば黒以外の点を描く", arguments: WaveformStyle.allCases)
    func drawsWithSound(style: WaveformStyle) throws {
        let renderer = try #require(WaveformRenderer(spec: WaveformSpec(style: style), size: CGSize(width: 320, height: 180)))
        var image: CGImage?
        // 見本の音は 0.5 秒ごとにキックがあるので、1 秒流せばリングも生まれる
        for step in 0...60 {
            let time = 1.0 + Double(step) / 60
            image = renderer.image(audio: SyntheticAudio.snapshot(at: time), time: time)
        }
        #expect(brightPixels(try #require(image)) > 20)
    }

    @Test("無音なら、平らな線か小さな点だけになる", arguments: WaveformStyle.allCases)
    func quietWhenSilent(style: WaveformStyle) throws {
        let renderer = try #require(WaveformRenderer(spec: WaveformSpec(style: style), size: CGSize(width: 320, height: 180)))
        var image: CGImage?
        for step in 0...30 {
            image = renderer.image(audio: .silent, time: Double(step) / 60)
        }
        let silent = brightPixels(try #require(image))
        let loud = try #require(WaveformRenderer(spec: WaveformSpec(style: style), size: CGSize(width: 320, height: 180)))
        var loudImage: CGImage?
        for step in 0...30 {
            let time = 1.0 + Double(step) / 60
            loudImage = loud.image(audio: SyntheticAudio.snapshot(at: time), time: time)
        }
        #expect(silent < brightPixels(try #require(loudImage)), "無音のほうが描く点が少ない")
        #expect(silent < 320 * 180 / 36 / 4, "無音で画面の 1/4 以上は光らない: \(silent)")
    }

    @Test("同じ時刻で何度呼ばれても、描くのは 1 回（残像が進まない）")
    func sameTimeCached() throws {
        let renderer = try #require(WaveformRenderer(spec: WaveformSpec(style: .radial), size: CGSize(width: 160, height: 90)))
        let a = renderer.image(audio: SyntheticAudio.snapshot(at: 1), time: 1)
        let b = renderer.image(audio: SyntheticAudio.snapshot(at: 1.2), time: 1)
        #expect(a === b)
    }

    @Test("オーバーレイでは黒が透明になり、処理解像度の大きさで出す")
    func transparentOverlay() throws {
        let input = AudioInput(capture: FakeAudioCapture())
        let source = try WaveformSource.open(WaveformSpec(style: .scope), maxLongSide: 1280, transparent: true, inputWithoutPermissionCheck: input)
        let frame = try #require(source.frame(at: 0))
        #expect(frame.extent == CGRect(x: 0, y: 0, width: 1280, height: 720))
        #expect(pixel(frame, x: 20, y: 700)[3] == 0, "線のない所は透明")
    }

    @Test("感度は 0.25〜4 倍に丸める")
    func sensitivityClamp() {
        #expect(WaveformSpec(style: .bars, sensitivity: 10).sensitivity == 4)
        #expect(WaveformSpec(style: .bars, sensitivity: 0).sensitivity == 0.25)
        var spec = WaveformSpec(style: .bars)
        spec.sensitivity = .nan
        #expect(spec.sensitivity == 1)
    }
}

@MainActor
struct WaveformLibraryTests {
    @Test("6 種類を保存して読み直せ、設定を直すとサムネイルを作り直す")
    func roundTrip() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let store = LibraryStore(directories: temp.libraryDirectories)
        let items = WaveformStyle.allCases.map { store.addWaveform(WaveformSpec(style: $0)) }
        for item in items {
            #expect(await store.thumbnail(for: item) != nil)
        }
        let updated = try #require(store.updateWaveform(items[0].id, spec: WaveformSpec(style: .rings, color: .rainbow, sensitivity: 2)))
        #expect(store.thumbnails.isInMemory(id: updated.id) == false)
        let reloaded = LibraryStore(directories: temp.libraryDirectories)
        #expect(reloaded.items.compactMap(\.waveform).map(\.style) == [.rings] + WaveformStyle.allCases.dropFirst())
        #expect(reloaded.items.first?.waveform == WaveformSpec(style: .rings, color: .rainbow, sensitivity: 2))
    }
}
