import Foundation
import FoundationModels
import Testing
@testable import SimpleVJ

struct GeneratorDesignMappingTests {
    @Test("言語モデルの答えをそのまま設定にする")
    func maps() {
        let spec = GeneratorDesignMapping.spec(pattern: "laser", primary: "pink", secondary: "cyan", speed: 0.8, beatSync: false)
        #expect(spec.pattern == .laser)
        #expect(spec.primary == .pink)
        #expect(spec.secondary == .cyan)
        #expect(spec.speed == 0.8)
        #expect(spec.beatSync == false)
    }

    @Test("知らない名前は既定の値で補う")
    func unknownNames() {
        let spec = GeneratorDesignMapping.spec(pattern: "fireworks", primary: "purple", secondary: "green", speed: 0.5, beatSync: true)
        #expect(spec.pattern == .gradient)
        #expect(spec.primary == GeneratorPattern.gradient.defaultSpec.primary)
        #expect(spec.secondary == GeneratorPattern.gradient.defaultSpec.secondary)
    }

    @Test("メインとサブが同じ色なら、サブを黒（黒どうしなら白）にする")
    func sameColors() {
        #expect(GeneratorDesignMapping.spec(pattern: "tunnel", primary: "cyan", secondary: "cyan", speed: 0.5, beatSync: true).secondary == .black)
        #expect(GeneratorDesignMapping.spec(pattern: "tunnel", primary: "black", secondary: "black", speed: 0.5, beatSync: true).secondary == .white)
    }

    @Test("速さは 0〜1 に収め、数でなければ 0.5 にする")
    func speed() {
        #expect(GeneratorDesignMapping.spec(pattern: "noise", primary: "white", secondary: "black", speed: 3, beatSync: true).speed == 1)
        #expect(GeneratorDesignMapping.spec(pattern: "noise", primary: "white", secondary: "black", speed: -1, beatSync: true).speed == 0)
        #expect(GeneratorDesignMapping.spec(pattern: "noise", primary: "white", secondary: "black", speed: .nan, beatSync: true).speed == 0.5)
    }

    @Test("言語モデルが選べる図柄と色は、どれもアプリの図柄と色に直せる（名前がそろっている）")
    func namesMatch() {
        guard #available(iOS 26.0, *) else { return }
        #expect(Set(IdeaPattern.allCases.map(\.rawValue)) == Set(GeneratorPattern.allCases.map(\.rawValue)))
        #expect(Set(IdeaColor.allCases.map(\.rawValue)) == Set(GeneratorColor.allCases.map(\.rawValue)))
    }

    @Test("作った設定を 1 行で説明する")
    func summary() {
        var spec = GeneratorPattern.laser.defaultSpec
        spec.speed = 0.7
        spec.beatSync = true
        #expect(AIGeneratorView.summary(spec) == "レーザー・ピンクと水色・速さ 70%・拍に合わせる")
    }
}

struct AIAvailabilityTests {
    @Test("使えない理由ごとに、利用者がすることの分かる文を出す")
    func messages() {
        guard #available(iOS 26.0, *) else { return }
        #expect(OnDeviceGeneratorDesigner.message(for: .deviceNotEligible).contains("対応していません"))
        #expect(OnDeviceGeneratorDesigner.message(for: .appleIntelligenceNotEnabled).contains("オンにしてください"))
        #expect(OnDeviceGeneratorDesigner.message(for: .modelNotReady).contains("準備中"))
    }

    @Test("iPadOS 26 より前では、使えないことだけを伝える")
    func unsupportedOS() async {
        let designer = UnsupportedGeneratorDesigner()
        #expect(designer.availability() == .unavailable("言葉から作る機能は iPadOS 26 以降で使えます。"))
        await #expect(throws: GeneratorDesignError.couldNotDesign) { try await designer.design("夜") }
    }

    @Test("エラーの文は日本語で、することが書いてある")
    func errorText() {
        #expect(GeneratorDesignError.couldNotDesign.errorDescription?.contains("言い方を変えて") == true)
        #expect(GeneratorDesignError.unsupportedLanguage.errorDescription?.contains("言語") == true)
        #expect(GeneratorDesignError.blockedBySafety.errorDescription?.contains("別の言い方に変えて") == true)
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
