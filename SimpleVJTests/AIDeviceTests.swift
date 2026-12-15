import Foundation
import Testing
@testable import SimpleVJ

/// 本物の言語モデルで作れるかを、実機（iPad）で確かめる。
/// シミュレーターにはモデルが入っていないので、シミュレーターでは何もしない
struct AIDeviceTests {
    @Test("実機: 言葉からシーンを作れる")
    func designsOnDevice() async throws {
        #if targetEnvironment(simulator)
        return
        #else
        let designer = SceneDesigners.make()
        guard case .available = designer.availability() else {
            print("[AI] 使えない: \(designer.availability())")
            return
        }
        for prompt in ["夜のクラブ、ネオン", "宇宙をゆっくり漂う", "テクノ、白黒", "夕暮れのビーチ", "レトロゲーム風", "深海の静けさ", "桜が舞う春", "未来都市"] {
            let start = Date()
            do {
                let spec = try await designer.design(prompt)
                print(String(format: "[AI] 「%@」→ %@（%.1f 秒）", prompt, AISceneView.summary(spec), Date().timeIntervalSince(start)))
                for layer in spec.layers {
                    print("[AI]    \(layer.shape.rawValue) \(layer.arrangement.rawValue) ×\(layer.count) \(layer.color.rawValue) 回転\(layer.rotation) 流れ\(layer.flow.rawValue)\(layer.flowSpeed) 伸縮\(layer.breathe) 弾む\(layer.beatBounce) 光る\(layer.beatFlash)")
                }
            } catch {
                // 安全確認で止まる言葉があるので、止まった言葉を記録して次へ進む
                print("[AI] 「\(prompt)」→ 失敗: \(error)")
            }
        }
        #endif
    }
}
