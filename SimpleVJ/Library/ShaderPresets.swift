import Foundation

/// アプリに入れた立体の見本。部品の関数と shade 関数を自分で書く（ファイル全体の書き方）。
/// 白・黒・濃紺・紫の背景の切り替え、遠近のある床やドット、うねって光る球、発光する格子のトンネル、
/// ハニカムなど、立体感と変化の複雑さに効く要素を取り入れている
enum ShaderPresets {
    static let all: [ShaderSpec] = [dotFloor, warpSphere, squareTunnel, honeycomb, ringFlow]

    /// 奥の地平線まで続く、点が並んだ床。カメラが床の上を滑るように進み、ゆっくり向きを変える
    static let dotFloor = ShaderSpec(name: "ドット格子の床", code: """
    float3 shade(float2 p, float t, float beat, float pulse, float3 c1, float3 c2, float3 bg, float section) {
        float yaw = sin(t * 0.15) * 0.6;
        float3 ro = float3(0.0, 1.2 + 0.2 * sin(t * 0.3), t * 1.5);
        float3 target = ro + float3(sin(yaw), -0.35, cos(yaw));
        float3 rd = cameraRay(p, ro, target, 1.4);
        float3 col = bg;
        if (rd.y < -0.001) {
            float d = -ro.y / rd.y;
            float2 g = (ro + rd * d).xz * 1.5;
            float2 cell = fract(g) - 0.5;
            float r = 0.1 + 0.06 * pulse;
            float aa = 0.02 + d * 0.006;
            float dots = 1.0 - smoothstep(r - aa, r + aa, length(cell));
            float fog = exp(-d * 0.08);
            float3 dotColor = hash21(floor(g)) > 0.85 ? c2 : c1;
            col = mix(bg, dotColor, dots * fog);
        }
        float horizon = exp(-abs(rd.y + 0.02) * 25.0);
        return mix(col, c2, horizon * 0.35);
    }
    """, primary: .red, secondary: .pink, mode: .file, background: .white)

    /// 遠近グリッドの床の上に、表面がノイズでうねって光る球が浮かぶ。外側に点の殻がもう 1 枚ある。拍で膨らむ
    static let warpSphere = ShaderSpec(name: "うねる球", code: """
    float sphereMap(float3 q, float t, float pulse) {
        float n = noise3(q * 1.8 + float3(0.0, t * 0.6, t * 0.3));
        return length(q) - (1.0 + 0.25 * pulse) - 0.3 * n;
    }

    float3 shade(float2 p, float t, float beat, float pulse, float3 c1, float3 c2, float3 bg, float section) {
        float a = t * 0.2;
        float3 ro = float3(sin(a) * 4.5, 0.9, cos(a) * 4.5);
        float3 rd = cameraRay(p, ro, float3(0.0, 0.1, 0.0), 1.5);
        float3 col = bg;
        if (rd.y < 0.0) {
            float fd = (-1.8 - ro.y) / rd.y;
            float2 g = (ro + rd * fd).xz;
            float2 f = abs(fract(g) - 0.5);
            float edge = 0.5 - max(f.x, f.y);
            float grid = 1.0 - smoothstep(0.0, 0.02 + fd * 0.004, edge);
            col = mix(bg, c2 * 0.7, grid * exp(-fd * 0.12));
        }
        float d = 0.0;
        float glowSum = 0.0;
        bool hit = false;
        for (int i = 0; i < 48; i++) {
            float h = sphereMap(ro + rd * d, t, pulse);
            glowSum += 0.03 / (0.03 + abs(h));
            if (h < 0.003) { hit = true; break; }
            d += h * 0.8;
            if (d > 12.0) { break; }
        }
        if (hit) {
            float3 q = ro + rd * d;
            float2 e = float2(0.01, 0.0);
            float3 n = normalize(float3(sphereMap(q + e.xyy, t, pulse) - sphereMap(q - e.xyy, t, pulse),
                                        sphereMap(q + e.yxy, t, pulse) - sphereMap(q - e.yxy, t, pulse),
                                        sphereMap(q + e.yyx, t, pulse) - sphereMap(q - e.yyx, t, pulse)));
            float rim = pow(1.0 - clamp(dot(n, -rd), 0.0, 1.0), 2.0);
            float diff = clamp(dot(n, normalize(float3(0.5, 0.8, 0.3))), 0.0, 1.0);
            col = c1 * (0.3 + 0.7 * diff) + float3(1.0) * rim * 0.7;
        }
        col += c1 * glowSum * 0.012;
        float b = dot(ro, rd);
        float c = dot(ro, ro) - 1.75 * 1.75;
        float disc = b * b - c;
        if (disc > 0.0) {
            float s = sqrt(disc);
            for (int k = 0; k < 2; k++) {
                float dd = -b + (k == 0 ? -s : s);
                if (dd > 0.0 && (!hit || dd < d)) {
                    float3 q = rotY(normalize(ro + rd * dd), t * 0.3);
                    float2 sp = float2(atan2(q.z, q.x) * 5.0, acos(clamp(q.y, -1.0, 1.0)) * 5.0);
                    float dots = 1.0 - smoothstep(0.08, 0.16, length(fract(sp) - 0.5));
                    col += c2 * dots * (k == 0 ? 0.9 : 0.35);
                }
            }
        }
        return col;
    }
    """, primary: .pink, secondary: .white, mode: .file, background: .purple)

    /// 発光する四角の枠が奥へ並び、その中を前へ進む。拍で光る
    static let squareTunnel = ShaderSpec(name: "格子のトンネル", code: """
    float3 shade(float2 p, float t, float beat, float pulse, float3 c1, float3 c2, float3 bg, float section) {
        float speed = 1.2;
        float travel = t * speed;
        float z0 = fract(travel);
        float base = floor(travel);
        float3 col = bg;
        for (int i = 0; i < 16; i++) {
            float z = (float(i) + 1.0 - z0) * 0.6;
            float size = 0.9 / z;
            float2 q = rotate(p, sin(t * 0.3) * 0.4 + float(i) * 0.04);
            float d = sdBox(q, float2(size * 1.6, size));
            float width = 0.003 + 0.012 / z;
            float fade = exp(-z * 0.35) * smoothstep(0.0, 0.5, z);
            float parity = fmod(base + float(i), 2.0);
            float3 frameColor = parity < 0.5 ? c1 : c2;
            col += frameColor * glow(d, width) * fade * (0.35 + 0.65 * pulse);
            float2 cell = abs(fract(q / size * 4.0) - 0.5);
            float inner = step(abs(d), size * 0.02) * step(0.45, max(cell.x, cell.y));
            col += frameColor * inner * fade * 0.3;
        }
        return col;
    }
    """, primary: .white, secondary: .pink, mode: .file, background: .black)

    /// 六角柱が密に並んだ面。カメラが上から回り込み、ノイズと拍で柱が伸び縮みする
    static let honeycomb = ShaderSpec(name: "ハニカム", code: """
    // 平面の位置 g がどの六角形に入るか（その中心）。2 つのずらした格子のうち近い方の中心を使う
    float2 hexCenter(float2 g) {
        float2 s = float2(1.0, 1.7320508);
        float2 h = s * 0.5;
        float2 a = g - s * floor(g / s) - h;
        float2 gb = g - h;
        float2 b = gb - s * floor(gb / s) - h;
        return g - (dot(a, a) < dot(b, b) ? a : b);
    }

    float cellHeight(float2 center, float t, float pulse) {
        // 乱数は少しの違いで値が大きく変わるので、中心を整数の番号にしてから使う（計算の誤差で高さが点ごとにばらつかないように）
        float2 id = float2(round(center.x * 2.0), round(center.y / 0.8660254));
        return 0.2 + 0.9 * noise(id * float2(0.175, 0.303) + float2(t * 0.25, t * 0.1)) + 0.5 * pulse * hash21(id);
    }

    // 中心 center・高さ height の六角柱までの距離
    float cellDistance(float3 q, float2 center, float height) {
        float2 local = q.xz - center;
        return sdHexPrism(float3(local.y, q.y - (-1.0 + height * 0.5), local.x), 0.44, height * 0.5);
    }

    // 六角形の中の点から、六角形のふちまでの平面の距離（中心から辺までは 0.5）
    float hexEdgeDistance(float2 local) {
        const float2 k = float2(-0.8660254, 0.5);
        float2 l = abs(float2(local.y, local.x));
        l -= 2.0 * min(dot(k, l), 0.0) * k;
        return 0.5 - l.y;
    }

    float3 shade(float2 p, float t, float beat, float pulse, float3 c1, float3 c2, float3 bg, float section) {
        float a = t * 0.12;
        float3 ro = float3(sin(a) * 6.0, 3.5 + sin(t * 0.2), cos(a) * 6.0);
        float3 rd = cameraRay(p, ro, float3(0.0, -1.0, 0.0), 1.4);
        // 柱はいちばん高くても y = 0.7 までなので、その高さまでは一気に進む（64 回を柱の間で使うため）
        float d = rd.y < 0.0 ? max((ro.y - 0.7) / -rd.y, 0.0) : 0.0;
        bool hit = false;
        float2 center = float2(0.0);
        float height = 0.0;
        for (int i = 0; i < 64; i++) {
            float3 q = ro + rd * d;
            center = hexCenter(q.xz);
            height = cellHeight(center, t, pulse);
            float h = cellDistance(q, center, height);
            if (h < 0.008) { hit = true; break; }
            // 隣の柱は高さが違うので、六角形のふちを越える手前でいったん止まり、隣の柱で測り直す
            float toEdge = max(hexEdgeDistance(q.xz - center), 0.0) / max(length(rd.xz), 0.001) + 0.003;
            d += min(max(h * 0.8, 0.005), toEdge);
            if (d > 25.0) { break; }
        }
        float3 col = bg;
        if (hit) {
            // 面の向きは、当たった六角柱だけで求める（隣の柱の面を拾ってまだらにならないように）
            float3 q = ro + rd * d;
            float2 e = float2(0.004, 0.0);
            float3 n = normalize(float3(cellDistance(q + e.xyy, center, height) - cellDistance(q - e.xyy, center, height),
                                        cellDistance(q + e.yxy, center, height) - cellDistance(q - e.yxy, center, height),
                                        cellDistance(q + e.yyx, center, height) - cellDistance(q - e.yyx, center, height)));
            float top = smoothstep(0.7, 0.95, n.y);
            float diff = clamp(dot(n, normalize(float3(0.4, 0.9, 0.2))), 0.0, 1.0);
            float3 surface = mix(c2 * 0.35, c1, top * clamp(height, 0.3, 1.0));
            col = surface * (0.35 + 0.65 * diff);
            col = mix(bg, col, exp(-d * 0.05));
        } else if (rd.y < 0.0) {
            // 柱の間まで届かなかった光は、柱の側面の色にする（すき間が黒く抜けないように）
            col = mix(bg, c2 * 0.15, exp(-d * 0.05));
        }
        return col;
    }
    """, primary: .yellow, secondary: .white, mode: .file, background: .black)

    /// 光るリングが少しずつ傾きながら奥へ並び、その中を前へ進む
    static let ringFlow = ShaderSpec(name: "光のリング", code: """
    float ringMap(float3 q, float t) {
        float spacing = 1.5;
        float id = round(q.z / spacing);
        float3 r = float3(q.x, q.y, q.z - spacing * id);
        r = rotX(rotY(r, sin(t * 0.5 + id) * 0.6), cos(t * 0.4 + id * 0.7) * 0.6);
        return sdTorus(float3(r.x, r.z, r.y), 1.2, 0.025);
    }

    float3 shade(float2 p, float t, float beat, float pulse, float3 c1, float3 c2, float3 bg, float section) {
        float3 ro = float3(0.0, 0.0, t * 2.0);
        float3 rd = normalize(float3(rotate(p, t * 0.1), 1.6));
        float d = 0.0;
        float glowSum = 0.0;
        for (int i = 0; i < 56; i++) {
            float h = ringMap(ro + rd * d, t);
            glowSum += exp(-d * 0.12) * 0.004 / (0.004 + h * h);
            d += max(h * 0.7, 0.02);
            if (d > 20.0) { break; }
        }
        float3 ringColor = mix(c1, c2, 0.3 + 0.3 * sin(t * 0.7));
        return bg + ringColor * glowSum * 0.03 * (0.6 + 0.8 * pulse);
    }
    """, primary: .cyan, secondary: .white, mode: .file, background: .navy)
}
