import UIKit
import os

/// シーンの接続・切断のログ（Console.app で subsystem com.github.cohalz.SimpleVJ を見る）
let sceneLog = Logger(subsystem: "com.github.cohalz.SimpleVJ", category: "Scene")

/// アプリ全体で 1 つずつ使うもの。外部ディスプレイのシーン（SwiftUI の外で UIKit が作る）からも参照する。
@MainActor
final class AppServices {
    static private(set) var shared: AppServices?

    let renderer: Renderer?
    let externalDisplay: ExternalDisplayController

    private var memoryWarningObserver: (any NSObjectProtocol)?

    private init(renderer: Renderer?) {
        self.renderer = renderer
        externalDisplay = ExternalDisplayController(renderer: renderer)
        // メモリ警告を受けたら描画のキャッシュを捨てる（サムネイルは LibraryStore が捨てる）
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [renderer] _ in
            sceneLog.info("メモリ警告を受けたので、描画のキャッシュを捨てる")
            renderer?.purgeCaches()
        }
    }

    /// アプリの起動時に 1 回だけ呼ぶ
    static func bootstrap() -> AppServices {
        if let shared { return shared }
        let services = AppServices(renderer: Renderer())
        shared = services
        return services
    }
}

/// 外部ディスプレイ用のシーンを、このアプリのシーンデリゲートで作らせる。
/// （指定しないと、iPad の画面がそのまま外部ディスプレイにミラーリングされる）
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        sceneLog.info("シーンの設定を求められた: role=\(connectingSceneSession.role.rawValue, privacy: .public)")
        if connectingSceneSession.role == .windowExternalDisplayNonInteractive {
            configuration.delegateClass = ExternalDisplaySceneDelegate.self
        }
        return configuration
    }
}

/// 外部ディスプレイ（HDMI・AirPlay）にマスター映像だけを全画面で出す。
/// ケーブルの抜き差しで落ちないよう、切断されたら描画対象から外してからウィンドウを捨てる。
final class ExternalDisplaySceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene,
              let services = AppServices.shared,
              let renderer = services.renderer
        else {
            sceneLog.error("外部ディスプレイのシーンを作れなかった（Renderer がない）")
            return
        }
        sceneLog.info("外部ディスプレイがつながった: \(windowScene.screen.nativeBounds.width)x\(windowScene.screen.nativeBounds.height)")

        let outputView = MetalOutputView(device: renderer.device, scaleMode: services.externalDisplay.scaleMode)
        let viewController = UIViewController()
        viewController.view = outputView
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = viewController
        window.backgroundColor = .black
        window.isHidden = false
        self.window = window

        services.externalDisplay.connect(target: outputView.target, resolution: windowScene.screen.nativeBounds.size)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        sceneLog.info("外部ディスプレイが外れた")
        AppServices.shared?.externalDisplay.disconnect()
        window?.isHidden = true
        window = nil
    }
}
