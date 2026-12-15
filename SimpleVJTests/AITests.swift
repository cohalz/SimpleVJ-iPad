import Foundation
import FoundationModels
import Testing
@testable import SimpleVJ

struct SceneDesignMappingTests {
    private func values(shape: String = "ring", motion: String = "spin", speed: String = "fast", beat: String = "bounce",
                        arrangement: String = "center", count: Int = 5, size: String = "large", color: String = "pink") -> SceneDesignMapping.LayerValues {
        SceneDesignMapping.LayerValues(shape: shape, motion: motion, speed: speed, beat: beat, arrangement: arrangement,
                                       count: count, size: size, color: color, glow: true)
    }

    @Test("言語モデルの答えをそのままシーンにする")
    func maps() {
        let spec = SceneDesignMapping.spec(name: "夜の輪", background: "gradient", backgroundColor: "black", backgroundColor2: "pink", layers: [values()])
        #expect(spec.name == "夜の輪")
        #expect(spec.background == .gradient)
        #expect(spec.backgroundColor2 == .pink)
        let layer = spec.layers[0]
        #expect(layer.shape == .ring && layer.arrangement == .center && layer.count == 5)
        #expect(layer.color == .pink && layer.additive && layer.beatBounce && !layer.beatFlash)
        #expect(layer.rotation == 0.9, "速い回転")
        #expect(layer.size == 0.75, "大きい")
    }

    @Test("動きの選択肢ごとに、回転・流れ・伸び縮みに直す", arguments: [
        ("spin", 0.5, SceneFlow.none, 0.0), ("spinReverse", -0.5, .none, 0.0),
        ("flowUp", 0.0, .up, 0.0), ("flowDown", 0.0, .down, 0.0), ("flowLeft", 0.0, .left, 0.0), ("flowRight", 0.0, .right, 0.0),
        ("breathe", 0.0, .none, 0.65),
    ])
    func motions(motion: String, rotation: Double, flow: SceneFlow, breathe: Double) {
        let spec = SceneDesignMapping.spec(name: "a", background: "solid", backgroundColor: "black", backgroundColor2: "black",
                                           layers: [values(motion: motion, speed: "medium", beat: "none")])
        let layer = spec.layers[0]
        #expect(layer.rotation == rotation)
        #expect(layer.flow == flow)
        #expect(abs(layer.breathe - breathe) < 1e-9)
        if flow != .none { #expect(layer.flowSpeed == 0.5) }
    }

    @Test("全部の層が止まっていたら、最初の層をゆっくり動かす（映像なので）")
    func neverAllStill() {
        let still = values(motion: "still", beat: "none")
        let spec = SceneDesignMapping.spec(name: "a", background: "solid", backgroundColor: "black", backgroundColor2: "black", layers: [still, still])
        #expect(!SceneDesignMapping.isStill(spec.layers[0]))
        #expect(SceneDesignMapping.isStill(spec.layers[1]), "2 枚目は止まったまま（止まった層があってもよい）")
    }

    @Test("知らない名前は既定の値で補い、数は範囲に収める")
    func unknownNames() {
        let spec = SceneDesignMapping.spec(name: "", background: "video", backgroundColor: "purple", backgroundColor2: "green",
                                           layers: [values(shape: "heart", motion: "zigzag", speed: "warp", beat: "clap", arrangement: "spiral", count: 400, size: "huge", color: "gold")])
        #expect(spec.name == "シーン")
        #expect(spec.background == .solid)
        #expect(spec.backgroundColor == .black)
        let layer = spec.layers[0]
        #expect(layer.shape == .circle && layer.arrangement == .center && layer.color == .white)
        #expect(layer.count == 30)
        #expect(layer.size == 0.4)
        #expect(!layer.beatBounce && !layer.beatFlash)
    }

    @Test("言語モデルが選べる名前は、どれもアプリの設定に直せる（名前がそろっている）")
    func namesMatch() {
        guard #available(iOS 26.0, *) else { return }
        #expect(Set(IdeaColor.allCases.map(\.rawValue)) == Set(GeneratorColor.allCases.map(\.rawValue)))
        #expect(Set(IdeaShape.allCases.map(\.rawValue)) == Set(SceneShape.allCases.map(\.rawValue)))
        #expect(Set(IdeaArrangement.allCases.map(\.rawValue)) == Set(SceneArrangement.allCases.map(\.rawValue)))
        #expect(Set(IdeaFlow.allCases.map(\.rawValue)) == Set(SceneFlow.allCases.map(\.rawValue)))
        #expect(Set(IdeaBackground.allCases.map(\.rawValue)) == Set(SceneBackground.allCases.map(\.rawValue)))
        // 動き・速さ・大きさ・拍の名前は、変換で使っている名前と同じ
        #expect(IdeaMotion.allCases.map(\.rawValue) == ["spin", "spinReverse", "flowUp", "flowDown", "flowLeft", "flowRight", "breathe", "still"])
        #expect(IdeaSpeed.allCases.map(\.rawValue) == ["slow", "medium", "fast"])
        #expect(IdeaSize.allCases.map(\.rawValue) == ["small", "medium", "large"])
        #expect(IdeaBeat.allCases.map(\.rawValue) == ["none", "bounce", "flash"])
    }

    @Test("作ったシーンを 1 行で説明する")
    func summary() {
        #expect(AISceneView.summary(SceneSpec.sample) == "ネオンの輪・層 2 枚・図形 36 個（輪、光の粒）")
    }
}

struct AIAvailabilityTests {
    @Test("使えない理由ごとに、利用者がすることの分かる文を出す")
    func messages() {
        guard #available(iOS 26.0, *) else { return }
        #expect(OnDeviceSceneDesigner.message(for: .deviceNotEligible).contains("対応していません"))
        #expect(OnDeviceSceneDesigner.message(for: .appleIntelligenceNotEnabled).contains("オンにしてください"))
        #expect(OnDeviceSceneDesigner.message(for: .modelNotReady).contains("準備中"))
    }

    @Test("iPadOS 26 より前では、使えないことだけを伝える")
    func unsupportedOS() async {
        let designer = UnsupportedSceneDesigner()
        #expect(designer.availability() == .unavailable("言葉から作る機能は iPadOS 26 以降で使えます。"))
        await #expect(throws: AIDesignError.couldNotDesign) { try await designer.design("夜") }
    }

    @Test("エラーの文は日本語で、することが書いてある")
    func errorText() {
        #expect(AIDesignError.couldNotDesign.errorDescription?.contains("言い方を変えて") == true)
        #expect(AIDesignError.unsupportedLanguage.errorDescription?.contains("言語") == true)
        #expect(AIDesignError.blockedBySafety.errorDescription?.contains("別の言い方に変えて") == true)
    }

    @Test("知らないエラーは「作れなかった」に分ける")
    func classifyUnknown() {
        guard #available(iOS 26.0, *) else { return }
        struct Other: Error {}
        #expect(OnDeviceSceneDesigner.classify(Other()) == .couldNotDesign)
    }
}

@MainActor
struct AIImageImportTests {
    @Test("作った画像（一時ファイル）を写して取り込み、元のファイルは残す。起動し直しても残る")
    func importsCopy() async throws {
        let temp = try TemporaryDirectory()
        let source = try MediaFixtures.makePNG(in: temp.url, width: 64, height: 64)
        let store = LibraryStore(directories: temp.libraryDirectories)

        let item = try await store.importImage(copyingFrom: source)
        #expect(item.kind == .image)
        #expect(item.fileName.hasSuffix(".png"))
        #expect(FileManager.default.fileExists(atPath: source.path(percentEncoded: false)), "元のファイルは消さない")
        #expect(FileManager.default.fileExists(atPath: store.url(for: item).path(percentEncoded: false)))

        let reopened = LibraryStore(directories: temp.libraryDirectories)
        #expect(reopened.items.map(\.id) == [item.id])
    }
}
