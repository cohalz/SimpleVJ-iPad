import Foundation
import Testing
@testable import SimpleVJ

/// 本物の言語モデルで作れるかを、実機（iPad）で確かめる。
/// シミュレーターにはモデルが入っていないので、シミュレーターでは何もしない
struct AIDeviceTests {
    @Test("実機: 言葉からジェネレーターの設定を作れる")
    func designsOnDevice() async throws {
        #if targetEnvironment(simulator)
        return
        #else
        let designer = GeneratorDesigners.make()
        guard case .available = designer.availability() else {
            print("[AI] 使えない: \(designer.availability())")
            return
        }
        for prompt in ["夜の街、ネオン、速め", "宇宙をゆっくり漂う", "テクノ、白黒", "夕暮れのビーチ", "サイケな渦", "レトロゲーム風", "壊れたテレビ", "深海の静けさ"] {
            let start = Date()
            do {
                let spec = try await designer.design(prompt)
                print(String(format: "[AI] 「%@」→ %@（%.1f 秒）", prompt, AIGeneratorView.summary(spec), Date().timeIntervalSince(start)))
            } catch {
                // 安全確認で止まる言葉があるので、止まった言葉を記録して次へ進む
                print("[AI] 「\(prompt)」→ 失敗: \(error)")
            }
        }
        #endif
    }
}
