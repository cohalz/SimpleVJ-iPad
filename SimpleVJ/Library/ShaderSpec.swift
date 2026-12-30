import CoreImage
import Foundation
import Metal
import os

// MARK: - 設定

/// プログラムの書き方
enum ShaderMode: String, Codable, CaseIterable, Sendable {
    /// 平面: `shade` 関数の中身だけを書く（AI が書く平面のプログラム）
    case body
    /// ファイル全体: 部品の関数と `shade` 関数を自分で書く（アプリに入れた立体の見本）
    case file
    /// 立体: 「表面までの距離」を返す `map` 関数の中身だけを書く。光を進める計算・陰影・霧はアプリが用意する
    case solid
}

/// 背景の色。16 拍ごとに白 → 黒 → 濃紺 → 紫と切り替えることもできる
enum ShaderBackground: String, Codable, CaseIterable, Sendable {
    case black, navy, purple, white
    /// 16 拍ごとに切り替える
    case cycle

    var displayName: String {
        switch self {
        case .black: "黒"
        case .navy: "濃紺"
        case .purple: "紫"
        case .white: "白"
        case .cycle: "16 拍ごと"
        }
    }

    /// 切り替える順番
    static let cycleOrder: [ShaderBackground] = [.white, .black, .navy, .purple]

    /// `section`（何番目の 16 拍か）のときの色
    func color(section: Int) -> SIMD3<Float> {
        switch self {
        case .black: SIMD3(0, 0, 0)
        case .navy: SIMD3(0x0A, 0x14, 0x32) / 255
        case .purple: SIMD3(0x40, 0x00, 0x2B) / 255
        case .white: SIMD3(0xF4, 0xF4, 0xF4) / 255
        case .cycle:
            Self.cycleOrder[((section % Self.cycleOrder.count) + Self.cycleOrder.count) % Self.cycleOrder.count].color(section: 0)
        }
    }
}

/// AI が書いたプログラムや、アプリに入れた立体の見本（GPU で 1 点ずつ色を決める）で描く素材の設定
struct ShaderSpec: Codable, Hashable, Sendable {
    var name: String
    /// プログラム（Metal Shading Language）。何を書くかは `mode` で決まる
    var code: String
    var primary: GeneratorColor
    var secondary: GeneratorColor
    var mode: ShaderMode = .body
    var background: ShaderBackground = .black

    init(name: String, code: String, primary: GeneratorColor, secondary: GeneratorColor, mode: ShaderMode = .body, background: ShaderBackground = .black) {
        self.name = name
        self.code = code
        self.primary = primary
        self.secondary = secondary
        self.mode = mode
        self.background = background
    }

    // 書き方と背景は後から足した項目なので、古い一覧（項目がない）も読めるようにする
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        code = try container.decode(String.self, forKey: .code)
        primary = try container.decode(GeneratorColor.self, forKey: .primary)
        secondary = try container.decode(GeneratorColor.self, forKey: .secondary)
        mode = try container.decodeIfPresent(ShaderMode.self, forKey: .mode) ?? .body
        background = try container.decodeIfPresent(ShaderBackground.self, forKey: .background) ?? .black
    }
}

extension ShaderSpec {
    /// 見本のプログラム（テスト、AI への例、AI が使えないときの確認用）
    static let samples: [ShaderSpec] = [
        ShaderSpec(name: "脈打つ輪", code: """
        float r = length(p);
        float rings = sin(r * 18.0 - t * 4.0) * 0.5 + 0.5;
        float w = smoothstep(0.6, 1.0, rings) * (0.4 + 0.6 * pulse);
        return mix(float3(0.0), c1, w) + c2 * glow(sdCircle(p, 0.2 + 0.1 * pulse), 0.05);
        """, primary: .cyan, secondary: .pink),
        ShaderSpec(name: "プラズマ", code: """
        float v = sin(p.x * 3.0 + t) + sin(p.y * 4.0 - t * 1.3) + sin((p.x + p.y) * 5.0 + t * 0.7);
        return mix(c1, c2, v * 0.25 + 0.5) * (0.6 + 0.4 * pulse);
        """, primary: .pink, secondary: .yellow),
        ShaderSpec(name: "回る格子", code: """
        float2 q = rotate(p, t * 0.3) * 4.0;
        float2 cell = fract(q) - 0.5;
        float d = sdBox(cell, float2(0.25 + 0.1 * pulse));
        float n = hash21(floor(q));
        return fill(d) * mix(c1, c2, n);
        """, primary: .white, secondary: .cyan),
    ]

    /// 立体の見本の「表面までの距離」（AI に立体を書かせるときの例）
    static let solidSamples: [ShaderSpec] = [
        ShaderSpec(name: "溶け合う球", code: """
        float3 a = float3(sin(t * 0.8) * 0.9, 0.0, 0.0);
        float d1 = sdSphere(q - a, 0.6 + 0.15 * pulse);
        float d2 = sdSphere(q + a, 0.6);
        float d3 = sdSphere(q - float3(0.0, cos(t * 0.6) * 0.8, 0.0), 0.45);
        return smin(smin(d1, d2, 0.4), d3, 0.4);
        """, primary: .pink, secondary: .cyan, mode: .solid, background: .purple),
        ShaderSpec(name: "ねじれる柱", code: """
        float3 r = q;
        r.xz = r.xz - 2.0 * round(r.xz / 2.0);
        r = rotY(r, q.y * 0.8 + t * 0.5);
        return sdBox3(r, float3(0.3 + 0.1 * pulse, 2.0, 0.3));
        """, primary: .yellow, secondary: .white, mode: .solid, background: .black),
    ]
}

// MARK: - プログラムの外側と検査

/// プログラムの外側（決まった部品と、1 点ずつ呼ぶ部分）はアプリが用意する。
/// AI が書くのは `shade`（平面）か `map`（立体）の中身だけ
enum ShaderTemplate {
    /// 部品（平面・立体の両方）。どの書き方でも先頭に置く。立体の距離の式の出典は THIRD_PARTY_NOTICES.md。
    /// 中の「//」の説明は、別の AI へのお願いの文にもそのまま載る（ShaderPaste.helperList）
    static let common = """
    #include <metal_stdlib>
    using namespace metal;

    struct VJUniforms {
        float2 size;
        float2 origin;
        float time;
        float beat;
        float pulse;
        float flip;
        float3 c1;
        float3 c2;
        float3 bg;
        float section;
    };

    // 0〜1 の乱数（同じ場所なら同じ値）
    float hash21(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
    float hash31(float3 p) { return fract(sin(dot(p, float3(127.1, 311.7, 74.7))) * 43758.5453); }
    // なめらかなノイズ（0〜1）
    float noise(float2 p) {
        float2 i = floor(p); float2 f = fract(p); float2 u = f * f * (3.0 - 2.0 * f);
        return mix(mix(hash21(i), hash21(i + float2(1, 0)), u.x), mix(hash21(i + float2(0, 1)), hash21(i + float2(1, 1)), u.x), u.y);
    }
    float noise3(float3 p) {
        float3 i = floor(p); float3 f = fract(p); float3 u = f * f * (3.0 - 2.0 * f);
        float a = mix(mix(hash31(i), hash31(i + float3(1, 0, 0)), u.x), mix(hash31(i + float3(0, 1, 0)), hash31(i + float3(1, 1, 0)), u.x), u.y);
        float b = mix(mix(hash31(i + float3(0, 0, 1)), hash31(i + float3(1, 0, 1)), u.x), mix(hash31(i + float3(0, 1, 1)), hash31(i + float3(1, 1, 1)), u.x), u.y);
        return mix(a, b, u.z);
    }
    // ノイズを 4 段重ねたもの（0〜1）
    float fbm(float2 p) { float v = 0.0; float a = 0.5; for (int i = 0; i < 4; i++) { v += a * noise(p); p *= 2.0; a *= 0.5; } return v; }
    // 原点を中心に a ラジアン回す
    float2 rotate(float2 p, float a) { float c = cos(a); float s = sin(a); return float2(c * p.x - s * p.y, s * p.x + c * p.y); }
    float3 rotY(float3 q, float a) { float2 r = rotate(q.xz, a); return float3(r.x, q.y, r.y); }
    float3 rotX(float3 q, float a) { float2 r = rotate(q.yz, a); return float3(q.x, r.x, r.y); }
    // 円・四角までの距離（内側はマイナス）
    float sdCircle(float2 p, float r) { return length(p) - r; }
    float sdBox(float2 p, float2 b) { float2 d = abs(p) - b; return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0); }
    // 立体までの距離（内側はマイナス）
    float sdSphere(float3 q, float r) { return length(q) - r; }
    float sdBox3(float3 q, float3 b) { float3 d = abs(q) - b; return length(max(d, 0.0)) + min(max(d.x, max(d.y, d.z)), 0.0); }
    // ドーナツ形（xz 平面に寝ている。R は輪の半径、r は太さ）
    float sdTorus(float3 q, float R, float r) { float2 d = float2(length(q.xz) - R, q.y); return length(d) - r; }
    // 六角柱（y が高さ方向。r は中心から辺までの長さ、h は高さの半分）
    float sdHexPrism(float3 q, float r, float h) {
        const float3 k = float3(-0.8660254, 0.5, 0.57735);
        q = abs(q);
        float2 xz = q.xz - 2.0 * min(dot(k.xy, q.xz), 0.0) * k.xy;
        float2 d = float2(length(xz - float2(clamp(xz.x, -k.z * r, k.z * r), r)) * sign(xz.y - r), q.y - h);
        return min(max(d.x, d.y), 0.0) + length(max(d, 0.0));
    }
    // 2 つの距離をなめらかにつなぐ（k が大きいほどなめらか）
    float smin(float a, float b, float k) { float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0); return mix(b, a, h) - k * h * (1.0 - h); }
    // k を省いたとき（AI が smin(a, b) と書くことがあるので用意しておく）
    float smin(float a, float b) { return smin(a, b, 0.3); }
    // 空間を c ごとに繰り返す（0 の向きは繰り返さない）
    float3 opRep(float3 q, float3 c) { return float3(c.x > 0.0 ? q.x - c.x * round(q.x / c.x) : q.x, c.y > 0.0 ? q.y - c.y * round(q.y / c.y) : q.y, c.z > 0.0 ? q.z - c.z * round(q.z / c.z) : q.z); }
    // 目 ro から target を見たときの、画面の位置 p の光の向き
    float3 cameraRay(float2 p, float3 ro, float3 target, float zoom) {
        float3 f = normalize(target - ro); float3 r = normalize(cross(float3(0.0, 1.0, 0.0), f)); float3 u = cross(f, r);
        return normalize(f * zoom + r * p.x + u * p.y);
    }
    // 距離から塗り（内側 1、外側 0）と光（線の近くほど明るい）を作る
    float fill(float d) { return 1.0 - smoothstep(0.0, 0.01, d); }
    float glow(float d, float width) { return width / (abs(d) + width); }
    // 色相 h（0〜1）の鮮やかな色
    float3 hsv(float h) { return clamp(abs(fract(h + float3(0.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0) - 1.0, 0.0, 1.0); }

    """

    /// 平面: shade の中身の前
    static let bodyOpen = """
    float3 shade(float2 p, float t, float beat, float pulse, float3 c1, float3 c2, float3 bg, float section) {

    """

    /// 立体: map の中身の前
    static let solidOpen = """
    float map(float3 q, float t, float beat, float pulse) {

    """

    /// 立体: map の後ろ。カメラが周りを回り、光を最大 64 回進めて表面を探し、陰影と霧と光のにじみを付ける
    static let solidShade = """

    }

    float3 normalAt(float3 q, float t, float beat, float pulse) {
        float2 e = float2(0.002, 0.0);
        return normalize(float3(map(q + e.xyy, t, beat, pulse) - map(q - e.xyy, t, beat, pulse),
                                map(q + e.yxy, t, beat, pulse) - map(q - e.yxy, t, beat, pulse),
                                map(q + e.yyx, t, beat, pulse) - map(q - e.yyx, t, beat, pulse)));
    }

    float3 shade(float2 p, float t, float beat, float pulse, float3 c1, float3 c2, float3 bg, float section) {
        float a = t * 0.15;
        float3 ro = float3(sin(a) * 4.5, 1.4 + 0.3 * sin(t * 0.2), cos(a) * 4.5);
        float3 rd = cameraRay(p, ro, float3(0.0), 1.6);
        float d = 0.0;
        float glowSum = 0.0;
        bool hit = false;
        for (int i = 0; i < 64; i++) {
            float h = map(ro + rd * d, t, beat, pulse);
            glowSum += 0.02 / (0.02 + abs(h));
            if (h < 0.002) { hit = true; break; }
            d += h * 0.9;
            if (d > 20.0) { break; }
        }
        float3 col = bg;
        if (hit) {
            float3 q = ro + rd * d;
            float3 n = normalAt(q, t, beat, pulse);
            float diff = clamp(dot(n, normalize(float3(0.6, 0.8, -0.4))), 0.0, 1.0);
            float rim = pow(1.0 - clamp(dot(n, -rd), 0.0, 1.0), 3.0);
            col = c1 * (0.2 + 0.8 * diff) + c2 * rim * (1.0 + pulse);
            col = mix(bg, col, exp(-d * 0.06));
        }
        return col + c2 * glowSum * 0.012 * (0.5 + pulse);
    }
    """

    /// 中身の後ろ（平面）
    static let bodyClose = "\n}\n"

    /// 1 点ずつ shade を呼ぶ部分。どの書き方でも最後に置く
    static let kernel = """

    kernel void vj_main(texture2d<float, access::write> out [[texture(0)]],
                        constant VJUniforms& u [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
        if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
        float row = u.flip > 0.5 ? float(out.get_height() - 1 - gid.y) : float(gid.y);
        float2 pixel = u.origin + float2(float(gid.x), row) + 0.5;
        float2 p = (pixel - u.size * 0.5) / (u.size.y * 0.5);
        float3 c = shade(p, u.time, u.beat, u.pulse, u.c1, u.c2, u.bg, u.section);
        c = select(c, float3(0.0), isnan(c));
        out.write(float4(clamp(c, 0.0, 1.0), 1.0), gid);
    }
    """

    /// 書き方ごとの、プログラムの前に置く部分
    static func head(_ mode: ShaderMode) -> String {
        switch mode {
        case .body: common + bodyOpen
        case .file: common
        case .solid: common + solidOpen
        }
    }

    /// 書き方ごとの、プログラムの後ろに置く部分
    static func tail(_ mode: ShaderMode) -> String {
        switch mode {
        case .body: bodyClose + kernel
        case .file: kernel
        case .solid: solidShade + kernel
        }
    }

    static func source(body: String, mode: ShaderMode = .body) -> String {
        head(mode) + body + tail(mode)
    }

    /// プログラムが始まる行（エラーの行番号を、書いたプログラムの行番号に直すため）
    static func firstLine(_ mode: ShaderMode) -> Int {
        head(mode).components(separatedBy: "\n").count
    }

    /// 平面の書き方で中身が始まる行（これまでの呼び方）
    static var bodyFirstLine: Int { firstLine(.body) }
}

enum ShaderError: Error, Equatable, LocalizedError {
    /// 読み込む前の検査で止めた（理由は AI に見せる文）
    case rejected(String)
    /// 読み込めなかった（エラーの文）
    case compileFailed(String)
    /// 重すぎる（1 フレームのミリ秒）
    case tooSlow(Double)
    /// 画面全体がほとんど同じ色（場所で色が変わらない）
    case flat
    /// この iPad で GPU が使えない
    case noDevice

    var errorDescription: String? {
        switch self {
        case .rejected(let reason): "使えない書き方があります: \(reason)"
        case .compileFailed(let message): "読み込めませんでした: \(message)"
        case .tooSlow(let ms): String(format: "重すぎます（1 フレーム %.1f ms）", ms)
        case .flat: "画面全体がほとんど同じ色です。画面の位置 p を使って、場所によって色や明るさが変わる絵にしてください"
        case .noDevice: "この iPad では GPU が使えません"
        }
    }
}

/// 読み込む前に、危ない書き方をしていないか調べる
enum ShaderValidator {
    static let maxLength = 4000
    /// 1 つの繰り返しの上限
    static let maxLoopCount = 64
    /// 使えない言葉（GPU を止めるもの・メモリに触るもの・外側を書き換えるもの）
    static let forbiddenWords = ["while", "goto", "device", "constant", "threadgroup", "texture", "sampler", "atomic",
                                 "kernel", "fragment", "vertex", "#", "[[", "asm", "volatile", "do {", "do{"]

    static func validate(_ body: String, mode: ShaderMode = .body) throws {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ShaderError.rejected("中身が空です") }
        // アプリに入れた立体の見本（ファイル全体）は部品の関数も含むので長め
        let limit = mode == .file ? maxLength * 3 : maxLength
        guard trimmed.count <= limit else { throw ShaderError.rejected("長すぎます（\(limit) 文字まで）") }
        for word in forbiddenWords where trimmed.contains(word) {
            throw ShaderError.rejected("「\(word)」は使えません")
        }
        guard trimmed.contains("return") else { throw ShaderError.rejected("最後に return float3(...) で色を返してください") }
        try validateLoops(trimmed)
    }

    /// for の繰り返しは、回数が数字で決まっていて \(maxLoopCount) 回以内のものだけ許す
    private static func validateLoops(_ body: String) throws {
        let pattern = #/for\s*\(([^;]*);([^;]*);/#
        for match in body.matches(of: pattern) {
            let condition = String(match.output.2)
            guard let limit = condition.firstMatch(of: #/<=?\s*(\d+)/#), let value = Int(limit.output.1) else {
                throw ShaderError.rejected("for の繰り返しの回数は「i < 8」のように数字で書いてください")
            }
            guard value <= maxLoopCount else {
                throw ShaderError.rejected("for の繰り返しは \(maxLoopCount) 回までにしてください")
            }
        }
    }
}

// MARK: - 読み込み

/// プログラムを読み込んで、GPU で動かせる形にする。同じプログラムは 1 回だけ読み込む
final class ShaderCompiler: @unchecked Sendable {
    static let shared = ShaderCompiler()

    let device: (any MTLDevice)?
    private let cache = OSAllocatedUnfairLock<[String: any MTLComputePipelineState]>(initialState: [:])

    init(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()) {
        self.device = device
    }

    /// 検査して読み込む。だめなら ShaderError
    func pipeline(for body: String, mode: ShaderMode = .body) throws -> any MTLComputePipelineState {
        let key = "\(mode.rawValue)\n\(body)"
        if let cached = cache.withLock({ $0[key] }) { return cached }
        try ShaderValidator.validate(body, mode: mode)
        guard let device else { throw ShaderError.noDevice }
        do {
            let library = try device.makeLibrary(source: ShaderTemplate.source(body: body, mode: mode), options: nil)
            guard let function = library.makeFunction(name: "vj_main") else { throw ShaderError.compileFailed("vj_main が見つかりません") }
            let pipeline = try device.makeComputePipelineState(function: function)
            cache.withLock { $0[key] = pipeline }
            return pipeline
        } catch let error as ShaderError {
            throw error
        } catch {
            throw ShaderError.compileFailed(Self.readableErrors(error.localizedDescription, mode: mode))
        }
    }

    func pipeline(for spec: ShaderSpec) throws -> any MTLComputePipelineState {
        try pipeline(for: spec.code, mode: spec.mode)
    }

    /// 読み込みのエラーから、エラーの行だけを取り出し、行番号を AI が書いた中身の行番号に直す（AI に見せて書き直させるため）
    static func readableErrors(_ message: String, mode: ShaderMode = .body) -> String {
        let offset = ShaderTemplate.firstLine(mode) - 1
        let lines = message.components(separatedBy: "\n").filter { $0.contains("error:") }
        let fixed = lines.prefix(5).map { line -> String in
            guard let match = line.firstMatch(of: #/program_source:(\d+):(\d+):\s*error:\s*(.*)/#), let number = Int(match.output.1) else {
                return line
            }
            return "\(number - offset) 行目: \(match.output.3)"
        }
        return fixed.isEmpty ? String(message.prefix(400)) : fixed.joined(separator: "\n")
    }
}

// MARK: - 描画

/// Core Image の中で、読み込んだプログラムを GPU で動かして 1 枚描く
final class ShaderProcessor: CIImageProcessorKernel {
    struct Uniforms {
        var size: SIMD2<Float>
        var origin: SIMD2<Float>
        var time: Float
        var beat: Float
        var pulse: Float
        /// 書き込む画像の行の向きを逆にするか（1 で逆）
        var flip: Float
        var c1: SIMD3<Float>
        var c2: SIMD3<Float>
        var bg: SIMD3<Float>
        /// 何番目の 16 拍か
        var section: Float
    }

    /// 書き込む画像の行が上から順か（Core Image の座標は下が原点）。テストで確かめた向き
    static let flipRows: Float = 1

    override class var outputFormat: CIFormat { .BGRA8 }

    override class func process(with inputs: [any CIImageProcessorInput]?, arguments: [String: Any]?, output: any CIImageProcessorOutput) throws {
        guard let pipeline = arguments?["pipeline"] as? any MTLComputePipelineState,
              var uniforms = arguments?["uniforms"] as? Uniforms,
              let commandBuffer = output.metalCommandBuffer,
              let texture = output.metalTexture,
              let encoder = commandBuffer.makeComputeCommandEncoder()
        else { return }
        uniforms.origin = SIMD2(Float(output.region.minX), Float(output.region.minY))
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(texture, index: 0)
        encoder.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        let width = pipeline.threadExecutionWidth
        let height = max(pipeline.maxTotalThreadsPerThreadgroup / width, 1)
        encoder.dispatchThreads(
            MTLSize(width: texture.width, height: texture.height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: width, height: height, depth: 1)
        )
        encoder.endEncoding()
    }
}

enum ShaderRenderer {
    /// `size` の大きさの絵を返す（extent は (0, 0, size)）。`transparent` なら黒い部分を透明にする（オーバーレイ用）。
    /// 読み込めないプログラムなら黒
    static func image(_ spec: ShaderSpec, pipeline: (any MTLComputePipelineState)?, size: CGSize, time: TimeInterval, beat: Double?, transparent: Bool = false) -> CIImage {
        let rect = CGRect(origin: .zero, size: CGSize(width: size.width.rounded(), height: size.height.rounded()))
        let black = CIImage(color: .black).cropped(to: rect)
        guard let pipeline else { return transparent ? CIImage.clear.cropped(to: rect) : black }
        let t = max(time, 0)
        let c1 = spec.primary.ciColor(time: t)
        let c2 = spec.secondary.ciColor(time: t, offset: 0.5)
        // 何番目の 16 拍か。拍の時計がないときは 120 BPM とみなす
        let section = Int(((beat ?? t * 2) / 16).rounded(.down))
        let uniforms = ShaderProcessor.Uniforms(
            size: SIMD2(Float(rect.width), Float(rect.height)),
            origin: .zero,
            time: Float(t),
            beat: Float(beat ?? 0),
            pulse: Float(GeneratorRenderer.beatPulse(beat)),
            flip: ShaderProcessor.flipRows,
            c1: SIMD3(Float(c1.red), Float(c1.green), Float(c1.blue)),
            c2: SIMD3(Float(c2.red), Float(c2.green), Float(c2.blue)),
            bg: spec.background.color(section: section),
            section: Float(section)
        )
        guard let drawn = try? ShaderProcessor.apply(withExtent: rect, inputs: nil, arguments: ["pipeline": pipeline, "uniforms": uniforms]) else {
            return black
        }
        // プログラムは画面の色（sRGB）の値で計算しているので、Core Image の計算用の色（光の強さに比例する値）に直す。
        // 直さないと暗い色ほど明るく出る（濃い紫が明るい赤紫になる）
        let opaque = drawn.matchedToWorkingSpace(from: CGColorSpace(name: CGColorSpace.sRGB)!)?.cropped(to: rect) ?? drawn.cropped(to: rect)
        return transparent ? GeneratorRenderer.blackToClear(opaque).cropped(to: rect) : opaque
    }

    static func cgImage(_ spec: ShaderSpec, size: CGSize, time: TimeInterval, beat: Double? = nil) -> CGImage? {
        let pipeline = try? ShaderCompiler.shared.pipeline(for: spec)
        let image = image(spec, pipeline: pipeline, size: size, time: time, beat: beat)
        return GeneratorRenderer.context.createCGImage(image, from: image.extent)
    }

    /// 画面の場所による色のばらつき（R・G・B それぞれの標準偏差のうち一番大きい値、0〜1）。いくつかの時刻のうち一番大きい値。
    /// 画面全体が同じ色で点滅するだけのプログラムを止めるため。明るさだけで測ると、ピンクと黄色のように
    /// 明るさの近い色で描いた絵を見落とすので、色ごとに測る
    static func spatialVariation(_ spec: ShaderSpec, pipeline: any MTLComputePipelineState) -> Double {
        let size = CGSize(width: 64, height: 36)
        var best = 0.0
        for time in [0.5, 1.3, 2.7] {
            let image = Self.image(spec, pipeline: pipeline, size: size, time: time, beat: time * 2)
            guard let cgImage = GeneratorRenderer.context.createCGImage(image, from: image.extent),
                  let data = cgImage.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { continue }
            let bytesPerPixel = cgImage.bitsPerPixel / 8
            for channel in 0..<3 {
                var values: [Double] = []
                for y in 0..<cgImage.height {
                    for x in 0..<cgImage.width {
                        values.append(Double(bytes[y * cgImage.bytesPerRow + x * bytesPerPixel + channel]) / 255)
                    }
                }
                let mean = values.reduce(0, +) / Double(values.count)
                let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
                best = max(best, variance.squareRoot())
            }
        }
        return best
    }

    /// 720p で何フレームか描き、1 フレームの平均の時間（ミリ秒）を測る。重すぎるプログラムを止めるため
    static func measure(_ spec: ShaderSpec, pipeline: any MTLComputePipelineState, frames: Int = 10) -> Double {
        guard let device = ShaderCompiler.shared.device, let queue = device.makeCommandQueue() else { return 0 }
        let context = CIContext(mtlCommandQueue: queue, options: [.cacheIntermediates: false])
        let size = CGSize(width: 1280, height: 720)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1280, height: 720, mipmapped: false)
        descriptor.usage = [.shaderWrite, .renderTarget]
        guard let texture = device.makeTexture(descriptor: descriptor) else { return 0 }
        var total = 0.0
        // 最初の 2 フレームは準備で遅いので数えない
        for i in 0..<(frames + 2) {
            let start = CFAbsoluteTimeGetCurrent()
            let image = Self.image(spec, pipeline: pipeline, size: size, time: Double(i) / 60, beat: Double(i) / 30)
            guard let buffer = queue.makeCommandBuffer() else { return 0 }
            let destination = CIRenderDestination(mtlTexture: texture, commandBuffer: buffer)
            _ = try? context.startTask(toRender: image, from: CGRect(origin: .zero, size: size), to: destination, at: .zero)
            buffer.commit()
            buffer.waitUntilCompleted()
            if i >= 2 { total += (CFAbsoluteTimeGetCurrent() - start) * 1000 }
        }
        return total / Double(frames)
    }
}

/// デッキに読み込んだプログラム。読み込みは開くときに 1 回だけ行い、毎フレーム GPU で描く
struct ShaderSource: FrameSource, @unchecked Sendable {
    let spec: ShaderSpec
    let pipeline: (any MTLComputePipelineState)?
    let size: CGSize
    let transparent: Bool

    static func open(_ spec: ShaderSpec, maxLongSide: CGFloat, transparent: Bool = false) async throws -> ShaderSource {
        let size = CGSize(width: maxLongSide.rounded(), height: (maxLongSide * 9 / 16).rounded())
        let pipeline = try await Task.detached(priority: .userInitiated) {
            try ShaderCompiler.shared.pipeline(for: spec)
        }.value
        return ShaderSource(spec: spec, pipeline: pipeline, size: size, transparent: transparent)
    }

    func frame(at time: TimeInterval) -> CIImage? {
        frame(at: time, beat: nil)
    }

    func frame(at time: TimeInterval, beat: Double?) -> CIImage? {
        ShaderRenderer.image(spec, pipeline: pipeline, size: size, time: time, beat: beat, transparent: transparent)
    }
}

enum ShaderSourceError: Error {
    case missingSpec
}
