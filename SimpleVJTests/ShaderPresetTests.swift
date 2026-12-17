import CoreImage
import Foundation
import Testing
@testable import SimpleVJ

struct ShaderPresetTests {
    private let size = CGSize(width: 320, height: 180)

    @Test("立体の見本と立体の例は、どれも読み込めて、処理解像度の大きさで描ける", arguments: ShaderPresets.all + ShaderSpec.solidSamples)
    func presets(spec: ShaderSpec) throws {
        let pipeline = try ShaderCompiler.shared.pipeline(for: spec)
        let image = ShaderRenderer.image(spec, pipeline: pipeline, size: size, time: 2.1, beat: 4.2)
        #expect(image.extent == CGRect(origin: .zero, size: size))
    }

    @Test("立体の見本は、場所で色が変わる絵になっている（AI のプログラムと同じ検査を通る）", arguments: ShaderPresets.all + ShaderSpec.solidSamples)
    func variation(spec: ShaderSpec) throws {
        let pipeline = try ShaderCompiler.shared.pipeline(for: spec)
        #expect(ShaderRenderer.spatialVariation(spec, pipeline: pipeline) >= ShaderDesigner.minVariation, "\(spec.name)")
    }

    @Test("立体の見本は、時刻が進むと絵が変わる", arguments: ShaderPresets.all)
    func animates(spec: ShaderSpec) throws {
        let pipeline = try ShaderCompiler.shared.pipeline(for: spec)
        let a = ShaderRenderer.image(spec, pipeline: pipeline, size: size, time: 1, beat: nil)
        let b = ShaderRenderer.image(spec, pipeline: pipeline, size: size, time: 2.5, beat: nil)
        // 空や点の間など、変わらない場所もあるので、画面全体に 10 × 6 の点を取る
        var before: [UInt8] = []
        var after: [UInt8] = []
        for i in 0..<60 {
            let x = CGFloat(i % 10) * 32 + 16
            let y = CGFloat(i / 10) * 30 + 15
            before += pixel(a, x: x, y: y)
            after += pixel(b, x: x, y: y)
        }
        #expect(before != after, "\(spec.name)")
    }

    @Test("背景を「16 拍ごと」にすると、白 → 黒 → 濃紺 → 紫と切り替わる")
    func backgroundCycle() throws {
        let spec = ShaderSpec(name: "背景", code: "return bg;", primary: .white, secondary: .black, background: .cycle)
        let pipeline = try ShaderCompiler.shared.pipeline(for: spec)
        func color(beat: Double) -> [UInt8] {
            pixel(ShaderRenderer.image(spec, pipeline: pipeline, size: size, time: 0, beat: beat), x: 160, y: 90)
        }
        #expect(isClose(color(beat: 1), (0xF4, 0xF4, 0xF4), tolerance: 4), "0 番目は白")
        #expect(isClose(color(beat: 17), (0, 0, 0), tolerance: 4), "1 番目は黒")
        #expect(isClose(color(beat: 33), (0x0A, 0x14, 0x32), tolerance: 4), "2 番目は濃紺")
        #expect(isClose(color(beat: 49), (0x40, 0x00, 0x2B), tolerance: 4), "3 番目は紫")
        #expect(isClose(color(beat: 65), (0xF4, 0xF4, 0xF4), tolerance: 4), "4 番目でまた白")
    }

    @Test("背景を決めた色にすると、拍が進んでも変わらない")
    func fixedBackground() throws {
        let spec = ShaderSpec(name: "背景", code: "return bg;", primary: .white, secondary: .black, background: .purple)
        let pipeline = try ShaderCompiler.shared.pipeline(for: spec)
        for beat in [1.0, 17, 33] {
            #expect(isClose(pixel(ShaderRenderer.image(spec, pipeline: pipeline, size: size, time: 0, beat: beat), x: 160, y: 90), (0x40, 0x00, 0x2B), tolerance: 4))
        }
    }

    @Test("書き方と背景がない古い保存データも読め、平面・黒になる")
    func decodesOldData() throws {
        let json = #"{"name":"古い","code":"return c1;","primary":"cyan","secondary":"pink"}"#
        let spec = try JSONDecoder().decode(ShaderSpec.self, from: Data(json.utf8))
        #expect(spec.mode == .body)
        #expect(spec.background == .black)
        #expect(spec.name == "古い")
    }

    @Test("書き方と背景は保存して読み直せる")
    func roundTrip() throws {
        let data = try JSONEncoder().encode(ShaderPresets.warpSphere)
        #expect(try JSONDecoder().decode(ShaderSpec.self, from: data) == ShaderPresets.warpSphere)
    }

    @Test("立体のエラーの行番号は、書いた map の中身の行番号になる")
    func solidErrorLine() {
        #expect {
            try ShaderCompiler.shared.pipeline(for: "float a = 1.0;\nreturn b;", mode: .solid)
        } throws: { error in
            guard case ShaderError.compileFailed(let message) = error else { return false }
            return message.contains("2 行目")
        }
    }
}

struct SolidShaderFixTests {
    @Test("立体: map の宣言ごと書いたときは中身だけにする")
    func stripsMapDeclaration() {
        let code = "float map(float3 q, float t, float beat, float pulse) {\n  return sdSphere(q, 1.0);\n}"
        #expect(ShaderCodeCleaner.clean(code, mode: .solid) == "return sdSphere(q, 1.0);")
    }

    @Test("立体: 渡される値（q など）を宣言し直していたら、入れ直す形にする")
    func redeclaredParameters() throws {
        let code = "float3 q = rotY(q, t);\nreturn sdBox3(q, float3(0.5));"
        let fixed = ShaderCodeCleaner.clean(code, mode: .solid)
        #expect(fixed.contains("q = rotY(q, t);") && !fixed.contains("float3 q"))
        _ = try ShaderCompiler.shared.pipeline(for: fixed, mode: .solid)
    }

    @Test("平面の p は、立体では付け替えない（立体には p がない）")
    func keepsPInSolid() {
        #expect(ShaderCodeCleaner.clean("float p = 1.0; return sdSphere(q, p);", mode: .solid).contains("float p = 1.0;"))
    }

    @Test("立体: smin は k を省いても読み込める（AI が smin(a, b) と書くことがある）")
    func sminWithoutK() throws {
        _ = try ShaderCompiler.shared.pipeline(for: "return smin(sdSphere(q, 0.5), sdBox3(q - float3(0.6, 0.0, 0.0), float3(0.3)));", mode: .solid)
    }
}
