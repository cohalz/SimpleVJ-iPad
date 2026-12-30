import Foundation
import Testing
@testable import SimpleVJ

struct ShaderPasteTests {
    /// 外の AI が返しそうな形（説明・コードブロック・#include 付き）
    private let answer = """
    こちらがプログラムです。

    ```metal
    #include <metal_stdlib>
    using namespace metal;

    float ring(float2 p, float r) { return glow(abs(length(p) - r), 0.02); }

    float3 shade(float2 p, float t, float beat, float pulse, float3 c1, float3 c2, float3 bg, float section) {
        float v = ring(p, 0.4 + 0.2 * pulse);
        return mix(bg, mix(c1, c2, 0.5 + 0.5 * p.x), v);
    }
    ```

    拍に合わせて輪が広がります。
    """

    @Test("お願いの文に、関数の形・作ってほしい映像・用意された関数・決まりが入る")
    func prompt() {
        let text = ShaderPaste.prompt(idea: "ネオンのトンネル")
        #expect(text.contains("float3 shade(float2 p, float t, float beat, float pulse, float3 c1, float3 c2, float3 bg, float section)"))
        #expect(text.contains("ネオンのトンネル"))
        #expect(text.contains("float smin(float a, float b, float k)"))
        #expect(text.contains("float3 cameraRay(float2 p, float3 ro, float3 target, float zoom)"))
        #expect(text.contains("64 回以下"))
        #expect(!text.contains("VJUniforms"), "アプリの中の仕組みは載せない")
        #expect(!text.contains("THIRD_PARTY_NOTICES"), "開発者向けのメモは載せない")
        #expect(ShaderPaste.prompt(idea: "  ").contains("VJ（クラブの映像）で映える"), "空なら決まった頼み方にする")
    }

    @Test("用意された関数の一覧は、アプリの部品から作る（説明も付く）")
    func helperList() {
        let list = ShaderPaste.helperList
        #expect(list.contains("- float hash21(float2 p)"))
        #expect(list.contains("- float3 hsv(float h)  // 色相 h（0〜1）の鮮やかな色"))
        #expect(list.components(separatedBy: "\n").count >= 20)
    }

    @Test("貼った文から、コードブロックの中身だけを取り出し、#include と using namespace を外す")
    func extract() {
        let code = ShaderPaste.extractCode(answer)
        #expect(code.hasPrefix("float ring("))
        #expect(code.hasSuffix("}"))
        #expect(!code.contains("#include"))
        #expect(!code.contains("using namespace"))
        #expect(!code.contains("拍に合わせて"))
        #expect(ShaderPaste.extractCode("float3 shade() { return 1; }") == "float3 shade() { return 1; }", "コードブロックがなければそのまま")
    }

    @Test("決まりを守ったプログラムは動き、名前・色・背景を付けたファイル全体の素材になる")
    func runs() throws {
        let outcome = try ShaderPaste.run(answer, name: "輪", primary: .pink, secondary: .cyan, background: .navy)
        #expect(outcome.spec.mode == .file)
        #expect(outcome.spec.name == "輪")
        #expect(outcome.spec.background == .navy)
        #expect(!outcome.isFlat)
        #expect(outcome.milliseconds >= 0)
    }

    @Test("画面全体が同じ色でも止めずに、注意だけ出す")
    func flatIsWarning() throws {
        let flat = "float3 shade(float2 p, float t, float beat, float pulse, float3 c1, float3 c2, float3 bg, float section) { return c1 * pulse; }"
        let outcome = try ShaderPaste.run(flat, name: "a", primary: .pink, secondary: .cyan, background: .black)
        #expect(outcome.isFlat)
    }

    @Test("shade がないと分かる理由で止める")
    func missingShade() {
        #expect(throws: ShaderError.self) {
            try ShaderPaste.run("float3 paint(float2 p) { return float3(1.0); }", name: "a", primary: .pink, secondary: .cyan, background: .black)
        }
    }

    @Test("読み込めないときは、貼ったプログラムの行番号でエラーを出し、元の AI に貼り返せる文にする")
    func compileErrorReport() {
        let broken = """
        float3 shade(float2 p, float t, float beat, float pulse, float3 c1, float3 c2, float3 bg, float section) {
            float v = length(p);
            return undefinedThing(v);
        }
        """
        do {
            _ = try ShaderPaste.run(broken, name: "a", primary: .pink, secondary: .cyan, background: .black)
            Issue.record("読み込めてしまった")
        } catch {
            let report = ShaderPaste.errorReport(error)
            #expect(report.contains("3 行目"), "\(report)")
            #expect(report.contains("undefinedThing"))
            #expect(report.contains("コードブロック 1 つで返して"))
        }
    }

    @Test("決まりに合わない書き方（多すぎる繰り返し・constant）は読み込む前に止め、理由を貼り返せる")
    func rejected() {
        let loop = "float3 shade(float2 p, float t, float beat, float pulse, float3 c1, float3 c2, float3 bg, float section) { float v = 0.0; for (int i = 0; i < 100; i++) { v += 0.01; } return float3(v); }"
        #expect(throws: ShaderError.self) {
            try ShaderPaste.run(loop, name: "a", primary: .pink, secondary: .cyan, background: .black)
        }
        do {
            _ = try ShaderPaste.run("constant float k = 1.0;\n" + loop, name: "a", primary: .pink, secondary: .cyan, background: .black)
        } catch {
            #expect(ShaderPaste.errorReport(error).contains("constant"))
        }
    }

    @Test("重すぎるときの文には、軽くする頼み方を添える")
    func tooSlowReport() {
        let report = ShaderPaste.errorReport(ShaderError.tooSlow(12.3))
        #expect(report.contains("12.3"))
        #expect(report.contains("8 ミリ秒以内"))
    }
}
