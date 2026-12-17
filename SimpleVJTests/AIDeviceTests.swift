import Foundation
import os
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

    @Test("実機: 言葉からプログラムを書かせ、何回目で使えるようになったかと重さを記録する")
    func writesShaderOnDevice() async throws {
        #if targetEnvironment(simulator)
        return
        #else
        let writer = ShaderWriters.make()
        guard case .available = writer.availability() else {
            print("[AI] 使えない: \(writer.availability())")
            return
        }
        // 揺らぎがあるので、同じ言い方を 2 回ずつ試す
        for prompt in ["水面のゆらぎ", "ネオンの波", "宇宙の渦", "オーロラ", "拍で広がる輪", "万華鏡"].flatMap({ [$0, $0] }) {
            let start = Date()
            let attempts = OSAllocatedUnfairLock(initialState: 0)
            do {
                let spec = try await ShaderDesigner(writer: writer).design(prompt) { number in attempts.withLock { $0 = number } }
                let pipeline = try ShaderCompiler.shared.pipeline(for: spec)
                let ms = ShaderRenderer.measure(spec, pipeline: pipeline)
                print(String(format: "[AI] 「%@」→ 「%@」%d 回目で成功（%.1f 秒、720p %.2f ms）", prompt, spec.name, attempts.withLock { $0 }, Date().timeIntervalSince(start), ms))
                print("[AI]    " + spec.code.replacingOccurrences(of: "\n", with: "\n[AI]    "))
            } catch {
                print("[AI] 「\(prompt)」→ 失敗（\(attempts.withLock { $0 }) 回）: \(error)")
            }
        }
        #endif
    }

    @Test("実機: 言葉から立体のプログラムを書かせる")
    func writesSolidShaderOnDevice() async throws {
        #if targetEnvironment(simulator)
        return
        #else
        let writer = ShaderWriters.make()
        guard case .available = writer.availability() else { return }
        for prompt in ["溶け合う球", "ねじれる柱の列", "回る立方体", "浮かぶドーナツ", "うねる球", "積み木の塔"] {
            let start = Date()
            let attempts = OSAllocatedUnfairLock(initialState: 0)
            do {
                let spec = try await ShaderDesigner(writer: writer).design(prompt, mode: .solid) { number in attempts.withLock { $0 = number } }
                let pipeline = try ShaderCompiler.shared.pipeline(for: spec)
                let ms = ShaderRenderer.measure(spec, pipeline: pipeline)
                print(String(format: "[AI] 立体「%@」→ 「%@」%d 回目で成功（%.1f 秒、720p %.2f ms）", prompt, spec.name, attempts.withLock { $0 }, Date().timeIntervalSince(start), ms))
                print("[AI]    " + spec.code.replacingOccurrences(of: "\n", with: "\n[AI]    "))
            } catch {
                print("[AI] 立体「\(prompt)」→ 失敗（\(attempts.withLock { $0 }) 回）: \(error)")
            }
        }
        #endif
    }
}
