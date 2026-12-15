import Foundation
import Testing
@testable import SimpleVJ

/// ビルド設定から生成される Info.plist の中身を確かめる。
/// テストはアプリをホストにして動くので、Bundle.main はアプリ本体を指す。
struct AppConfigurationTests {
    private let info = Bundle.main.infoDictionary ?? [:]

    @Test("フォトライブラリ利用の説明文が入っている")
    func photoLibraryUsageDescription() {
        let text = info["NSPhotoLibraryUsageDescription"] as? String
        #expect(text?.isEmpty == false)
    }

    @Test("対象は iPad のみ（UIDeviceFamily = 2）")
    func iPadOnly() {
        let families = info["UIDeviceFamily"] as? [Int]
        #expect(families == [2])
    }

    @Test("最低 OS は iPadOS 17.0")
    func minimumOSVersion() {
        let version = info["MinimumOSVersion"] as? String
        #expect(version == "17.0")
    }

    @Test("画面の向きは横向きだけ")
    func landscapeOnly() {
        let orientations = Set(info["UISupportedInterfaceOrientations~ipad"] as? [String] ?? [])
        #expect(orientations == [
            "UIInterfaceOrientationLandscapeLeft",
            "UIInterfaceOrientationLandscapeRight",
        ])
    }

    @Test("外部ディスプレイ用のシーンのロールを宣言し、このアプリのシーンデリゲートで作る")
    func externalDisplaySceneIsDeclared() throws {
        let manifest = try #require(info["UIApplicationSceneManifest"] as? [String: Any])
        let configurations = try #require(manifest["UISceneConfigurations"] as? [String: Any])
        let external = try #require(configurations["UIWindowSceneSessionRoleExternalDisplayNonInteractive"] as? [[String: Any]])
        let delegateName = try #require(external.first?["UISceneDelegateClassName"] as? String)
        #expect(delegateName == "SimpleVJ.ExternalDisplaySceneDelegate")
        #expect(NSClassFromString(delegateName) != nil, "宣言したクラスが実在する")
    }
}
