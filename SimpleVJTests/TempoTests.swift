import Foundation
import Testing
@testable import SimpleVJ

struct BeatClockTests {
    @Test("BPM 120 では 0.5 秒で 1 拍進み、4 拍で小節が戻る")
    func beatPosition() {
        let clock = BeatClock(bpm: 120, origin: 10)
        #expect(clock.beatPosition(at: 10) == 0)
        #expect(clock.beatPosition(at: 10.5) == 1)
        #expect(clock.beatInBar(at: 10.0) == 1)
        #expect(clock.beatInBar(at: 10.5) == 2)
        #expect(clock.beatInBar(at: 11.75) == 4)
        #expect(clock.beatInBar(at: 12.0) == 1)
        // 1 拍目より前の時刻でも 1〜4 に収まる
        #expect(clock.beatInBar(at: 9.6) == 4)
    }

    @Test("BPM を変えても、その時刻の拍の位置は変わらない")
    func setBPMKeepsPosition() {
        var clock = BeatClock(bpm: 120, origin: 0)
        let before = clock.beatPosition(at: 3.3)
        clock.setBPM(90, at: 3.3)
        #expect(abs(clock.beatPosition(at: 3.3) - before) < 1e-9)
        #expect(clock.bpm == 90)
    }

    @Test("Restart で、押した瞬間が 1 拍目になる")
    func restart() {
        var clock = BeatClock(bpm: 120, origin: 0)
        clock.restart(at: 7.3)
        #expect(clock.beatPosition(at: 7.3) == 0)
        #expect(clock.beatInBar(at: 7.3) == 1)
    }

    @Test("BPM は 40〜240 に収める", arguments: [(10.0, 40.0), (500.0, 240.0), (Double.nan, 120.0), (128.0, 128.0)])
    func clamp(input: Double, expected: Double) {
        #expect(BeatClock(bpm: input).bpm == expected)
    }
}

struct TapTempoTests {
    @Test("1 回目では決まらず、2 回目から間隔で BPM を出す")
    func firstTapReturnsNil() {
        var tap = TapTempo()
        #expect(tap.tap(at: 0) == nil)
        #expect(tap.tap(at: 0.5) == 120)
    }

    @Test("叩いた間隔の平均を使う")
    func average() throws {
        var tap = TapTempo()
        _ = tap.tap(at: 0)
        _ = tap.tap(at: 0.5)
        _ = tap.tap(at: 1.0)
        // 間隔 0.5, 0.5, 0.4 → 平均 0.4667 秒 → 約 128.6 BPM
        let result = tap.tap(at: 1.4)
        let bpm = try #require(result)
        #expect(abs(bpm - 60 / (1.4 / 3)) < 1e-9)
    }

    @Test("平均に使うのは直近 8 回の間隔まで")
    func onlyRecentIntervals() throws {
        var tap = TapTempo()
        // 最初は 1 秒間隔（60 BPM）で 5 回
        var time = 0.0
        for _ in 0..<5 {
            _ = tap.tap(at: time)
            time += 1
        }
        // そのあと 0.5 秒間隔（120 BPM）で 8 回叩くと、平均は 120 だけになる
        time -= 0.5
        var last: Double?
        for _ in 0..<8 {
            last = tap.tap(at: time)
            time += 0.5
        }
        #expect(try #require(last) == 120)
    }

    @Test("2 秒より間があくと数え直す")
    func resetAfterGap() {
        var tap = TapTempo()
        _ = tap.tap(at: 0)
        _ = tap.tap(at: 0.5)
        #expect(tap.tap(at: 3.0) == nil, "間があいたので 1 回目からやり直す")
        let bpm = tap.tap(at: 3.4)
        #expect(abs((bpm ?? 0) - 150) < 1e-9)
    }

    @Test("極端に速い・遅いタップは 40〜240 に収める")
    func clamps() {
        var fast = TapTempo()
        _ = fast.tap(at: 0)
        #expect(fast.tap(at: 0.05) == 240)

        var slow = TapTempo()
        _ = slow.tap(at: 0)
        #expect(slow.tap(at: 1.9) == 40)
    }
}

struct AutoSwitchTests {
    private func value(_ mode: AutoSwitchMode, _ beat: Double, beats: Int = 4, parity: Int = 0) -> Double? {
        AutoSwitchPlan.crossfade(mode: mode, beatPosition: beat, beatsPerSwitch: beats, parity: parity)
    }

    @Test("Stop では値を出さない（手の操作のまま）")
    func stop() {
        #expect(value(.stop, 1.3) == nil)
    }

    @Test("Cut は区切りの頭で一瞬で切り替わる")
    func cut() {
        #expect(value(.cut, 0) == 0)
        #expect(value(.cut, 3.99) == 0)
        #expect(value(.cut, 4) == 1)
        #expect(value(.cut, 7.5) == 1)
        #expect(value(.cut, 8) == 0)
    }

    @Test("Mix は区切りの間ずっと、一定の速さでフェードして往復する")
    func mix() {
        #expect(value(.mix, 0) == 0)
        #expect(value(.mix, 1) == 0.25)
        #expect(value(.mix, 2) == 0.5)
        #expect(value(.mix, 3) == 0.75)
        #expect(value(.mix, 4) == 1)
        #expect(value(.mix, 6) == 0.5)
        #expect(value(.mix, 8) == 0)
    }

    @Test("Half は区切りの前半は止まり、後半の半分でフェードする")
    func half() {
        #expect(value(.half, 0) == 0)
        #expect(value(.half, 1.9) == 0)
        #expect(value(.half, 2) == 0)
        #expect(value(.half, 3) == 0.5)
        #expect(value(.half, 4) == 1)
        #expect(value(.half, 5.5) == 1)
        #expect(value(.half, 7) == 0.5)
        #expect(value(.half, 8) == 0)
    }

    @Test("SwitchDuration を変えると区切りの長さが変わる")
    func beatsPerSwitch() {
        #expect(value(.cut, 1, beats: 1) == 1)
        #expect(value(.mix, 4, beats: 8) == 0.5)
        #expect(value(.cut, 15.9, beats: 16) == 0)
        #expect(value(.cut, 16, beats: 16) == 1)
    }

    @Test("parity を 1 にすると A と B が入れ替わる")
    func parityFlips() {
        #expect(value(.cut, 0, parity: 1) == 1)
        #expect(value(.mix, 2, parity: 1) == 0.5)
        #expect(value(.mix, 1, parity: 1) == 0.75)
    }

    @Test("始めたときの位置に合わせて、区切りの頭がいまの側になる", arguments: [0.0, 0.2, 0.8, 1.0])
    func parityMatchesCurrentSide(current: Double) {
        let clock = BeatClock(bpm: 120, origin: 0)
        for time in [0.0, 1.7, 2.1, 5.3] {
            let parity = AutoSwitchPlan.parity(matching: current, clock: clock, beatsPerSwitch: 4, at: time)
            let segmentStart = (clock.beatPosition(at: time) / 4).rounded(.down) * 4
            let start = AutoSwitchPlan.crossfade(mode: .cut, beatPosition: segmentStart, beatsPerSwitch: 4, parity: parity)
            #expect(start == (current >= 0.5 ? 1 : 0), "time=\(time)")
        }
    }
}

@MainActor
struct TempoControllerTests {
    /// テストで進められる時計
    private final class FakeClock {
        var now: TimeInterval = 100
    }

    private func make(crossfade: Double = 0) throws -> (TempoController, MixController, Renderer, FakeClock) {
        let renderer = try #require(Renderer())
        let mix = MixController(renderer: renderer)
        mix.crossfade = crossfade
        let fake = FakeClock()
        let tempo = TempoController(renderer: renderer, mix: mix, now: { fake.now })
        mix.tempo = tempo
        return (tempo, mix, renderer, fake)
    }

    @Test("TAP を叩くと BPM が変わり、Renderer の計画にも入る")
    func tapChangesBPM() throws {
        let (tempo, mix, renderer, clock) = try make()
        _ = mix
        tempo.mode = .mix
        tempo.tap()
        clock.now += 0.4
        tempo.tap()
        clock.now += 0.4
        tempo.tap()
        #expect(abs(tempo.bpm - 150) < 1e-9)
        #expect(renderer.currentState.autoSwitch?.clock.bpm == tempo.bpm)
    }

    @Test("− / ＋ で 1 ずつ変わる")
    func nudge() throws {
        let (tempo, mix, _, _) = try make()
        _ = mix
        tempo.nudge(by: 1)
        #expect(tempo.bpm == 121)
        tempo.nudge(by: -1)
        tempo.nudge(by: -1)
        #expect(tempo.bpm == 119)
    }

    @Test("Stop 以外にすると Renderer に計画が入り、Stop で外れる")
    func modeRoutesToRenderer() throws {
        let (tempo, mix, renderer, _) = try make()
        _ = mix
        #expect(renderer.currentState.autoSwitch == nil)
        tempo.mode = .half
        #expect(renderer.currentState.autoSwitch?.mode == .half)
        tempo.beatsPerSwitch = 8
        #expect(renderer.currentState.autoSwitch?.beatsPerSwitch == 8)
        tempo.mode = .stop
        #expect(renderer.currentState.autoSwitch == nil)
    }

    @Test("B が映っているときに始めると、B から切り替えを始める")
    func startsFromCurrentSide() throws {
        // MixController は TempoController から弱参照なので、テストでも持っておく
        let (tempo, mix, renderer, clock) = try make(crossfade: 1)
        tempo.mode = .cut
        #expect(mix.crossfade == 1)
        let plan = try #require(renderer.currentState.autoSwitch)
        #expect(plan.crossfade(at: clock.now) == 1)
    }

    @Test("自動切り替え中に手でクロスフェーダーを動かすと Stop に戻り、手の値になる")
    func manualCrossfadeStopsAutoSwitch() throws {
        let (tempo, mix, renderer, clock) = try make()
        tempo.mode = .mix
        clock.now += 1 // 2 拍進む → Mix で 0.5 の位置
        mix.setCrossfadeManually(0.9)

        #expect(tempo.mode == .stop)
        #expect(renderer.currentState.autoSwitch == nil)
        #expect(mix.crossfade == 0.9)
        #expect(renderer.currentState.crossfade == 0.9)
    }

    @Test("自動切り替え中にカットを押すと、いま映っている側の反対へ切り替えて Stop に戻る")
    func cutDuringAutoSwitch() throws {
        let (tempo, mix, _, clock) = try make()
        tempo.mode = .cut
        clock.now += 2.1 // 4 拍を過ぎて B に切り替わったあと
        #expect(tempo.currentCrossfade() == 1)

        mix.cut()

        #expect(tempo.mode == .stop)
        #expect(mix.crossfade == 0, "B が映っていたので A に切り替える")
    }

    @Test("Stop に戻すと、止めた時点の位置がクロスフェーダーに残る")
    func stopKeepsPosition() throws {
        let (tempo, mix, renderer, clock) = try make()
        tempo.mode = .mix
        clock.now += 1.5 // 3 拍 → 0.75
        tempo.mode = .stop
        #expect(abs(mix.crossfade - 0.75) < 1e-9)
        #expect(abs(renderer.currentState.crossfade - 0.75) < 1e-9)
    }

    @Test("Restart すると、いま映っている側から区切りを数え直す")
    func restartKeepsSide() throws {
        let (tempo, mix, _, clock) = try make()
        _ = mix
        tempo.mode = .cut
        clock.now += 2.3 // B の区切りの途中
        #expect(tempo.currentCrossfade() == 1)
        tempo.restart()
        #expect(tempo.currentCrossfade() == 1)
        #expect(tempo.beatInBar() == 1)
        clock.now += 2.0 // 4 拍後に A へ
        #expect(tempo.currentCrossfade() == 0)
    }

    @Test("描画の状態は、フレームの時刻から自動切り替えの値を出す")
    func effectiveCrossfade() {
        var state = PipelineState()
        state.crossfade = 0.3
        #expect(state.effectiveCrossfade(at: 5) == 0.3)
        state.autoSwitch = AutoSwitchPlan(clock: BeatClock(bpm: 120, origin: 0), mode: .mix, beatsPerSwitch: 4)
        #expect(state.effectiveCrossfade(at: 1) == 0.5)
    }
}
