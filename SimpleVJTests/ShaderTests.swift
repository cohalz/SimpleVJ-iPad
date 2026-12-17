import CoreImage
import Foundation
import Metal
import Testing
@testable import SimpleVJ

struct ShaderTests {
    private let size = CGSize(width: 320, height: 180)

    private func render(_ code: String, time: TimeInterval = 1, beat: Double? = nil, transparent: Bool = false) throws -> CIImage {
        let spec = ShaderSpec(name: "テスト", code: code, primary: .red, secondary: .cyan)
        let pipeline = try ShaderCompiler.shared.pipeline(for: code)
        return ShaderRenderer.image(spec, pipeline: pipeline, size: size, time: time, beat: beat, transparent: transparent)
    }

    @Test("見本のプログラムは、どれも読み込めて、処理解像度の大きさで描ける", arguments: ShaderSpec.samples)
    func samples(spec: ShaderSpec) throws {
        let pipeline = try ShaderCompiler.shared.pipeline(for: spec.code)
        let image = ShaderRenderer.image(spec, pipeline: pipeline, size: size, time: 1.3, beat: 2.6)
        #expect(image.extent == CGRect(origin: .zero, size: size))
        _ = pixel(image, x: 160, y: 90)
    }

    @Test("上下の向き: p.y がプラスの側が画面の上になる")
    func orientation() throws {
        let image = try render("return p.y > 0.0 ? float3(1.0, 0.0, 0.0) : float3(0.0, 0.0, 1.0);")
        // Core Image の座標は下が原点なので、y が大きいほど画面の上
        #expect(isClose(pixel(image, x: 160, y: 170), (255, 0, 0)), "上は赤")
        #expect(isClose(pixel(image, x: 160, y: 10), (0, 0, 255)), "下は青")
    }

    @Test("左右の向き: p.x がプラスの側が画面の右になる。p の縦は -1〜1")
    func coordinates() throws {
        let image = try render("return float3(p.x > 0.0 ? 1.0 : 0.0, abs(p.y) < 1.0 ? 1.0 : 0.0, 0.0);")
        #expect(isClose(pixel(image, x: 310, y: 90), (255, 255, 0)), "右")
        #expect(isClose(pixel(image, x: 10, y: 90), (0, 255, 0)), "左")
    }

    @Test("色・時刻・拍の値がプログラムに渡る")
    func uniforms() throws {
        // c1 は赤、c2 は水色。拍の頭では pulse が 1
        let colors = try render("return c1;")
        #expect(isClose(pixel(colors, x: 160, y: 90), (255, 38, 38), tolerance: 6))
        let pulse = try render("return float3(pulse);", beat: 4.0)
        #expect(pixel(pulse, x: 160, y: 90)[0] > 250)
        let noBeat = try render("return float3(pulse);", beat: nil)
        #expect(pixel(noBeat, x: 160, y: 90)[0] < 5, "拍がないときは 0")
        let time = try render("return float3(fract(t));", time: 0.5)
        #expect(abs(Int(pixel(time, x: 160, y: 90)[0]) - 128) < 30)
    }

    @Test("同じ時刻なら同じ絵、時刻が進むと変わる")
    func deterministic() throws {
        let code = ShaderSpec.samples[1].code
        let a = try render(code, time: 2)
        let b = try render(code, time: 2)
        let c = try render(code, time: 2.5)
        #expect(pixel(a, x: 100, y: 60) == pixel(b, x: 100, y: 60))
        #expect(pixel(a, x: 100, y: 60) != pixel(c, x: 100, y: 60))
    }

    @Test("オーバーレイでは黒い部分が透明になる")
    func transparent() throws {
        let image = try render("return length(p) < 0.3 ? float3(1.0) : float3(0.0);", transparent: true)
        #expect(pixel(image, x: 5, y: 5)[3] < 5, "角は透明")
        #expect(pixel(image, x: 160, y: 90)[3] > 240, "中央は不透明")
    }

    @Test("非数（NaN）は黒にする")
    func nanIsBlack() throws {
        let image = try render("float z = 0.0; return float3(z / z);")
        #expect(isClose(pixel(image, x: 160, y: 90), (0, 0, 0)))
    }

    @Test("読み込めないプログラムは、エラーの行を AI が書いた中身の行番号で返す")
    func compileError() {
        let code = "float a = 1.0;\nreturn float3(a, b, 0.0);"
        #expect {
            try ShaderCompiler.shared.pipeline(for: code)
        } throws: { error in
            guard case ShaderError.compileFailed(let message) = error else { return false }
            return message.contains("2 行目") && message.contains("b")
        }
    }

    @Test("読み込めないプログラムの絵は黒（落ちない）")
    func missingPipeline() {
        let spec = ShaderSpec(name: "x", code: "", primary: .red, secondary: .cyan)
        let image = ShaderRenderer.image(spec, pipeline: nil, size: size, time: 0, beat: nil)
        #expect(image.extent == CGRect(origin: .zero, size: size))
        #expect(isClose(pixel(image, x: 160, y: 90), (0, 0, 0)))
    }

    @Test("画面全体が同じ色のプログラムは、場所によるばらつきが小さい。見本は大きい")
    func variation() throws {
        let flat = ShaderSpec(name: "x", code: "float r = sin(t * 12.0) * 0.5 + 0.5; return mix(c1, c2, r);", primary: .cyan, secondary: .pink)
        let flatPipeline = try ShaderCompiler.shared.pipeline(for: flat.code)
        #expect(ShaderRenderer.spatialVariation(flat, pipeline: flatPipeline) < ShaderDesigner.minVariation)
        for sample in ShaderSpec.samples {
            let pipeline = try ShaderCompiler.shared.pipeline(for: sample.code)
            #expect(ShaderRenderer.spatialVariation(sample, pipeline: pipeline) >= ShaderDesigner.minVariation, "\(sample.name)")
        }
    }

    @Test("Swift とプログラムで、渡す値の並びと大きさがそろっている")
    func uniformsLayout() {
        // Metal の構造体: float2 ×2、float ×4、float3 ×3（16 バイトずつ）、float、全体は 16 の倍数
        #expect(MemoryLayout<ShaderProcessor.Uniforms>.stride == 96)
        #expect(MemoryLayout<ShaderProcessor.Uniforms>.offset(of: \.c1) == 32)
        #expect(MemoryLayout<ShaderProcessor.Uniforms>.offset(of: \.c2) == 48)
        #expect(MemoryLayout<ShaderProcessor.Uniforms>.offset(of: \.bg) == 64)
        #expect(MemoryLayout<ShaderProcessor.Uniforms>.offset(of: \.section) == 80)
    }
}

struct ShaderValidatorTests {
    @Test("危ない書き方は読み込む前に止める", arguments: [
        "while (true) {} return float3(0.0);",
        "for (int i = 0; i < 1000; i++) {} return float3(0.0);",
        "for (int i = 0; i < n; i++) {} return float3(0.0);",
        "device float* x; return float3(0.0);",
        "#include <x>\nreturn float3(0.0);",
        "float3 c = float3(1.0);",
        "",
    ])
    func rejects(code: String) {
        #expect(throws: ShaderError.self) { try ShaderValidator.validate(code) }
    }

    @Test("回数が数字で 64 回以内の for は許す")
    func allowsBoundedLoops() throws {
        try ShaderValidator.validate("float v = 0.0; for (int i = 0; i < 8; i++) { v += 0.1; } for (int j = 0; j <= 64; j++) { v += 0.0; } return float3(v);")
    }

    @Test("長すぎるプログラムは止める")
    func tooLong() {
        let code = String(repeating: "float a = 1.0;\n", count: 400) + "return float3(0.0);"
        #expect(throws: ShaderError.self) { try ShaderValidator.validate(code) }
    }

    @Test("見本のプログラムは検査を通る", arguments: ShaderSpec.samples)
    func samplesPass(spec: ShaderSpec) throws {
        try ShaderValidator.validate(spec.code)
    }
}
