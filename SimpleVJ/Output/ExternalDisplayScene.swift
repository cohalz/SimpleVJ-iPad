import SwiftUI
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
    private var diagnosticObservers: [any NSObjectProtocol] = []

    private init(renderer: Renderer?) {
        self.renderer = renderer
        externalDisplay = ExternalDisplayController(renderer: renderer)
        // メモリ警告を受けたら描画のキャッシュを捨てる（サムネイルは LibraryStore が捨てる）
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [renderer] _ in
            DiagnosticLog.write("メモリ警告を受けたので、描画のキャッシュを捨てる")
            renderer?.purgeCaches()
        }
        observeForDiagnostics()
    }

    /// 画面やシーンのつながり方を記録する（外部ディスプレイが期待どおりに動かないときの調査用）
    private func observeForDiagnostics() {
        let center = NotificationCenter.default
        let sceneEvents: [(Notification.Name, String)] = [
            (UIScene.willConnectNotification, "シーンがつながる"),
            (UIScene.didDisconnectNotification, "シーンが切れた"),
        ]
        for (name, label) in sceneEvents {
            diagnosticObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
                // queue: .main なので、メインスレッドで呼ばれる（コンパイラーはそれを知らないので警告が出る）
                let role = (note.object as? UIScene)?.session.role.rawValue ?? "?"
                DiagnosticLog.write("\(label): role=\(role)")
            })
        }
        // UIScreen の通知は非推奨だが、外部ディスプレイが見えているかを確かめる手がかりになるので記録には使う
        let screenEvents: [(Notification.Name, String)] = [
            (UIScreen.didConnectNotification, "画面がつながった"),
            (UIScreen.didDisconnectNotification, "画面が切れた"),
        ]
        for (name, label) in screenEvents {
            diagnosticObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    DiagnosticLog.write("\(label): 画面の数=\(UIScreen.screens.count)")
                }
            })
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
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let roles = application.openSessions.map(\.role.rawValue).joined(separator: ",")
        DiagnosticLog.write("起動: version=\(version) 画面の数=\(UIScreen.screens.count) 開いているシーン=[\(roles)] 複数シーン=\(application.supportsMultipleScenes)")
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        DiagnosticLog.write("シーンの設定を求められた: role=\(connectingSceneSession.role.rawValue)")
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
            DiagnosticLog.write("外部ディスプレイのシーンを作れなかった（Renderer がない）")
            return
        }
        DiagnosticLog.write("外部ディスプレイがつながった: \(Int(windowScene.screen.nativeBounds.width))x\(Int(windowScene.screen.nativeBounds.height))")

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
        DiagnosticLog.write("外部ディスプレイが外れた")
        AppServices.shared?.externalDisplay.disconnect()
        window?.isHidden = true
        window = nil
    }
}

/// iOS 27 以降で、外部ディスプレイ用のシーンをシステムに登録する見えないビューコントローラー。
/// iOS 27 の SDK でビルドしたアプリは、Info.plist の宣言だけでは外部ディスプレイ用のシーンが作られず、
/// ビューコントローラーから「シーンアクセサリ」として登録する必要がある（登録しないとミラーリングのまま）。
/// iOS 26 以前は、これまでどおり Info.plist の宣言で作られる。
final class ExternalDisplayAccessoryViewController: UIViewController {
    /// 登録を持ち続ける（手放すと外部ディスプレイに出なくなる）
    private var registration: AnyObject?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        register()
    }

    private func register() {
        guard #available(iOS 27.0, *) else {
            DiagnosticLog.write("iOS 26 以前なので、外部ディスプレイは Info.plist の宣言で作られる")
            return
        }
        let configuration = UISceneConfiguration(name: "External Display", sessionRole: .windowExternalDisplayNonInteractive)
        configuration.delegateClass = ExternalDisplaySceneDelegate.self
        let registration = registerSceneAccessory(.externalNonInteractive(sceneConfiguration: configuration))
        registration.isEnabled = true
        self.registration = registration
        DiagnosticLog.write("外部ディスプレイのシーンアクセサリを登録した: 使える=\(registration.isAvailable)")
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // 使えるかどうかは layoutSubviews の時点で更新されるので、変わったら記録する
        guard #available(iOS 27.0, *), let registration = registration as? UISceneAccessoryRegistration else { return }
        if registration.isAvailable != lastAvailable {
            lastAvailable = registration.isAvailable
            DiagnosticLog.write("外部ディスプレイのシーンアクセサリ: 使える=\(registration.isAvailable)")
        }
    }

    private var lastAvailable: Bool?
}

/// SwiftUI の画面に、外部ディスプレイのシーンアクセサリを登録するビューコントローラーを置く
struct ExternalDisplayAccessory: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> ExternalDisplayAccessoryViewController {
        ExternalDisplayAccessoryViewController()
    }

    func updateUIViewController(_ controller: ExternalDisplayAccessoryViewController, context: Context) {}
}
