import CoreImage
import Foundation
import os
import Testing
@testable import SimpleVJ

/// 決まった順にプログラムを返す、偽の AI。受け取った頼みごとの文も覚えておく
private final class FakeWriter: ShaderWriting, @unchecked Sendable {
    private let drafts: OSAllocatedUnfairLock<[ShaderDraft]>
    let requests = OSAllocatedUnfairLock<[String]>(initialState: [])
    let modes = OSAllocatedUnfairLock<[ShaderMode]>(initialState: [])

    init(_ codes: [String]) {
        drafts = OSAllocatedUnfairLock(initialState: codes.map { ShaderDraft(name: "テスト", code: $0, primary: .cyan, secondary: .pink) })
    }

    func availability() -> AIAvailability { .available }

    func write(_ request: String, mode: ShaderMode) async throws -> ShaderDraft {
        requests.withLock { $0.append(request) }
        modes.withLock { $0.append(mode) }
        return drafts.withLock { $0.isEmpty ? ShaderDraft(name: "x", code: "", primary: .white, secondary: .black) : $0.removeFirst() }
    }
}

struct ShaderDesignerTests {
    /// 読み込みだけ確かめる（シミュレーターの GPU は遅いので、重さは測らない）
    private let compileOnly: @Sendable (ShaderSpec) throws -> Void = { spec in
        _ = try ShaderCompiler.shared.pipeline(for: spec)
    }

    @Test("1 回目で読み込めれば、そのまま返す")
    func firstTry() async throws {
        let writer = FakeWriter([ShaderSpec.samples[0].code])
        let spec = try await ShaderDesigner(writer: writer, check: compileOnly).design("輪")
        #expect(spec.code == ShaderSpec.samples[0].code)
        #expect(spec.primary == .cyan && spec.secondary == .pink)
        #expect(writer.requests.withLock { $0 } == ["輪"])
    }

    @Test("読み込めなかったら、エラーと前のプログラムを見せて書き直させる")
    func retriesWithError() async throws {
        let broken = "return float3(a, 0.0, 0.0);"
        let writer = FakeWriter([broken, ShaderSpec.samples[1].code])
        let attempts = OSAllocatedUnfairLock<[Int]>(initialState: [])
        let spec = try await ShaderDesigner(writer: writer, check: compileOnly).design("波") { number in
            attempts.withLock { $0.append(number) }
        }
        #expect(spec.code == ShaderSpec.samples[1].code)
        #expect(attempts.withLock { $0 } == [1, 2])
        let second = try #require(writer.requests.withLock { $0 }.last)
        #expect(second.contains("1 行目"), "エラーの行番号を見せる")
        #expect(second.contains(broken), "前のプログラムを見せる")
        #expect(second.contains("「波」"), "最初の頼みごとも見せる")
    }

    @Test("危ない書き方も、理由を見せて書き直させる")
    func retriesAfterRejection() async throws {
        let writer = FakeWriter(["while (true) {} return float3(0.0);", ShaderSpec.samples[2].code])
        _ = try await ShaderDesigner(writer: writer, check: compileOnly).design("格子")
        let second = try #require(writer.requests.withLock { $0 }.last)
        #expect(second.contains("while"))
    }

    @Test("重すぎるときも書き直させる")
    func retriesWhenTooSlow() async throws {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let slowOnce: @Sendable (ShaderSpec) throws -> Void = { _ in
            let count = calls.withLock { $0 += 1; return $0 }
            if count == 1 { throw ShaderError.tooSlow(20) }
        }
        let writer = FakeWriter([ShaderSpec.samples[0].code, ShaderSpec.samples[1].code])
        let spec = try await ShaderDesigner(writer: writer, check: slowOnce).design("輪")
        #expect(spec.code == ShaderSpec.samples[1].code)
        #expect(writer.requests.withLock { $0 }.last?.contains("重すぎます") == true)
    }

    @Test("3 回書き直してもだめなら、最後の理由を付けてあきらめる")
    func givesUp() async {
        let writer = FakeWriter(["return x;", "return y;", "return z;", ShaderSpec.samples[0].code])
        await #expect {
            try await ShaderDesigner(writer: writer, check: compileOnly).design("何か")
        } throws: { error in
            guard case ShaderDesignError.gaveUp(let reason) = error else { return false }
            return reason.contains("z")
        }
        #expect(writer.requests.withLock { $0.count } == ShaderDesigner.maxAttempts)
    }

    @Test("立体を頼むと、AI に立体の書き方を伝え、立体・紫の背景の素材にする。書き直しも map の中身を頼む")
    func solid() async throws {
        let writer = FakeWriter(["return x;", ShaderSpec.solidSamples[0].code])
        let spec = try await ShaderDesigner(writer: writer, check: compileOnly).design("球", mode: .solid)
        #expect(spec.mode == .solid)
        #expect(spec.background == .purple)
        #expect(writer.modes.withLock { $0 } == [.solid, .solid])
        #expect(writer.requests.withLock { $0 }.last?.contains("map の中身") == true)
    }

    @Test("AI が付けがちな囲みや関数の宣言を取り除く")
    func cleaner() {
        #expect(ShaderCodeCleaner.clean("```metal\nreturn float3(1.0);\n```") == "return float3(1.0);")
        #expect(ShaderCodeCleaner.clean("float3 shade(float2 p, float t, float beat, float pulse, float3 c1, float3 c2) {\n  return c1;\n}") == "return c1;")
        #expect(ShaderCodeCleaner.clean("  return c2;  ") == "return c2;")
    }

    @Test("あきらめたときの文は、何回書き直したかと理由を伝える")
    func gaveUpText() {
        let text = ShaderDesignError.gaveUp("読み込めませんでした").errorDescription ?? ""
        #expect(text.contains("3 回") && text.contains("読み込めませんでした") && text.contains("言い方を変えて"))
    }
}

@MainActor
struct ShaderLibraryTests {
    @Test("プログラムの素材は保存され、色を直しても起動し直しても残る")
    func persists() throws {
        let temp = try TemporaryDirectory()
        let store = LibraryStore(directories: temp.libraryDirectories)
        let item = store.addShader(ShaderSpec.samples[0])
        var spec = ShaderSpec.samples[0]
        spec.primary = .rainbow
        #expect(store.updateShader(item.id, spec: spec)?.shader == spec)
        let reopened = LibraryStore(directories: temp.libraryDirectories)
        #expect(reopened.items.first?.shader == spec)
    }

    @Test("デッキに読み込むと、処理解像度で拍を受け取って描く")
    func source() async throws {
        let item = MediaItem(id: UUID(), kind: .shader, fileName: "", addedAt: .now, shader: ShaderSpec.samples[0])
        let source = try await DeckController.openSource(item, url: URL(filePath: "/dev/null"), maxLongSide: 1280)
        let frame = try #require(source.frame(at: 1, beat: 2))
        #expect(frame.extent.size == CGSize(width: 1280, height: 720))
    }

    @Test("読み込めないプログラムは、デッキに読み込むときにエラーになる（黒い画面のまま流れない）")
    func brokenSource() async {
        let broken = ShaderSpec(name: "x", code: "return nothing;", primary: .white, secondary: .black)
        let item = MediaItem(id: UUID(), kind: .shader, fileName: "", addedAt: .now, shader: broken)
        await #expect(throws: ShaderError.self) {
            _ = try await DeckController.openSource(item, url: URL(filePath: "/dev/null"), maxLongSide: 1280)
        }
    }
}

struct ShaderCodeFixTests {
    private func compiles(_ code: String) -> Bool {
        (try? ShaderCompiler.shared.pipeline(for: ShaderCodeCleaner.clean(code))) != nil
    }

    @Test("部品と同じ名前の変数は「名前_v」に付け替え、部品の呼び出しはそのまま残す")
    func renamesShadowingVariables() {
        let code = "float glow = 0.2;\nfloat d = sdCircle(p, glow);\nreturn c1 * glow(d, 0.05) + float3(glow);"
        let fixed = ShaderCodeCleaner.clean(code)
        #expect(fixed.contains("float glow_v = 0.2;"))
        #expect(fixed.contains("sdCircle(p, glow_v)"))
        #expect(fixed.contains("glow(d, 0.05)"))
        #expect(fixed.contains("float3(glow_v)"))
        #expect(!compilesRaw(code), "直す前は読み込めない")
        #expect(compiles(code), "直したあとは読み込める")
    }

    @Test("Metal の関数と同じ名前の変数（length など）も付け替える")
    func renamesBuiltinShadowing() {
        let code = "float length = length(p); return float3(length);"
        #expect(compiles(code))
    }

    @Test("渡される値（beat・pulse など）を宣言し直していたら、入れ直す形にする")
    func redeclaredParameters() {
        let code = "float beat = sin(t);\nfloat pulse = beat * 0.5;\nfloat3 c1 = float3(1.0);\nreturn c1 * (length(p) + pulse);"
        #expect(!compilesRaw(code), "直す前は読み込めない")
        let fixed = ShaderCodeCleaner.clean(code)
        #expect(fixed.contains("beat = sin(t);") && !fixed.contains("float beat"))
        #expect(compiles(code), "直したあとは読み込める")
        #expect(ShaderCodeCleaner.clean("float beats = 1.0; return float3(beats);").contains("float beats"), "似た名前の変数はそのまま")
    }

    @Test("呼び出していない名前の変数は付け替えない")
    func keepsOtherVariables() {
        let code = "float r = length(p);\nreturn float3(r);"
        #expect(ShaderCodeCleaner.clean(code) == code)
    }

    @Test("; のない return と、最後の文に ; を補う")
    func addsSemicolons() {
        #expect(compiles("float r = length(p);\nreturn float3(r)"))
        #expect(compiles("float r = length(p);\nreturn mix(c1, c2, r)\n"))
        #expect(ShaderCodeCleaner.clean("return c1") == "return c1;")
    }

    @Test("1 行に詰めた文を ; ごとに改行する。for の中では改行しない")
    func splitsStatements() {
        let fixed = ShaderCodeCleaner.clean("float v = 0.0; for (int i = 0; i < 4; i++) { v += 0.1; } return float3(v);")
        #expect(fixed.contains("for (int i = 0; i < 4; i++)"))
        #expect(fixed.components(separatedBy: "\n").count >= 3)
        #expect(compiles(fixed))
    }

    @Test("書き直しに失敗したとき、前の映像が残っていることを添える")
    func failureMessage() {
        #expect(AIShaderView.failureMessage("だめでした", previous: nil) == "だめでした")
        let message = AIShaderView.failureMessage("だめでした", previous: ShaderSpec.samples[0])
        #expect(message.contains("だめでした") && message.contains("「脈打つ輪」はそのまま残っています"))
    }

    @Test("見本のプログラムは、直しても変わらず読み込める", arguments: ShaderSpec.samples)
    func samplesUnchanged(spec: ShaderSpec) {
        #expect(compiles(spec.code))
    }

    private func compilesRaw(_ code: String) -> Bool {
        (try? ShaderCompiler.shared.pipeline(for: code)) != nil
    }
}
