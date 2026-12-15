# SimpleVJ

自分の用途に絞って作っている、iPad 用の VJ アプリ。落ちないことを最優先にする。

- 対象: iPadOS 17 以降の iPad（iPhone には対応しない）
- 言語: Swift 6 / SwiftUI
- 描画: Core Image（Metal バックエンド）

## 必要なもの

- Xcode 16 以降（`SimpleVJ.xcodeproj` はフォルダー同期形式なので、それより古い Xcode では開けない）
- 自分の Apple ID（無料の Personal Team で入れる）
- iPad と、Mac につなぐ USB-C ケーブル

## シミュレーターでビルド・テストする

Xcode で `SimpleVJ.xcodeproj` を開き、iPad のシミュレーターを選んで ⌘R（実行）か ⌘U（テスト）。
コマンドラインでは次のように実行する（`name=` は `xcrun simctl list devices` に出る iPad の名前に合わせる）。

```bash
xcodebuild test -project SimpleVJ.xcodeproj -scheme SimpleVJ -destination 'platform=iOS Simulator,name=iPad Air 11-inch (M4)'
```

## iPad にインストールする（Personal Team）

1. Xcode の Settings → Accounts で自分の Apple ID を追加する
2. `SimpleVJ.xcodeproj` を開き、ターゲット SimpleVJ の Signing & Capabilities で次を設定する
   - Team: 自分の名前（Personal Team）を選ぶ
   - Bundle Identifier: 既定は `com.github.cohalz.SimpleVJ`。「すでに使われている」と出たら、自分だけの値に変える
3. iPad を Mac に USB-C でつなぎ、iPad で「このコンピュータを信頼」を選ぶ
4. iPad でデベロッパモードを有効にする（初回だけ）
   - 設定 → プライバシーとセキュリティ → デベロッパモードをオンにし、再起動後に「オンにする」を選ぶ
   - 項目が出ないときは、一度 Xcode から iPad に実行しようとすると出てくる
5. Xcode の実行先に iPad を選んで ⌘R
6. 初回は iPad 側で「信頼されていないデベロッパ」と出るので、設定 → 一般 → VPN とデバイス管理 で自分の Apple ID を信頼する

### 7 日ごとの再インストール

Personal Team で署名したアプリは、インストールから 7 日で起動できなくなる。期限が切れたら iPad をつなぎ、手順 5 をもう一度行う（アプリ内のライブラリはそのまま残る）。
本番の前日などに入れ直しておくと安心。

### Personal Team で使わない機能

Push 通知、iCloud など、Personal Team で使えない capability は使わない。

## 外部出力（HDMI・AirPlay）を確かめる

外部ディスプレイにはマスター映像だけを全画面で出し、iPad には操作画面を残す。プレビュー右上のバッジに接続状態が出て、押すと Fit / Fill を切り替えられる。

- 実機: USB-C の HDMI アダプターでつなぐか、コントロールセンターの画面ミラーリングで AirPlay 先を選ぶ
- iPad の 設定 → マルチタスクとジェスチャ を「フルスクリーンApp」にしておく（「ウインドウ表示アプリ」では iPad 全体のミラーリングになることがある。2026-12-15 に iPad Air M3・iPadOS 27 で確認）
- シミュレーターの外部画面（`xcrun simctl io <device> screenConfig --display=external power on`）は、何も描かれず確認に使えなかった

再生中に何度か抜き差しして、落ちないこと・つなぎ直すと映像が戻ることを確かめる。

iOS 27 の SDK でビルドしたアプリは、Info.plist の宣言だけでは外部ディスプレイ用のシーンが作られない。
操作画面のビューコントローラーから `registerSceneAccessory(.externalNonInteractive(...))` で登録している（`ExternalDisplayAccessoryViewController`）。

## 実機で起きたことを調べる

起動・シーン・画面の接続・メモリ警告は、アプリの `Documents/diagnostics.log` に記録している。iPad を Mac につないで取り出す。

```bash
xcrun devicectl device copy from --device <iPad の UDID> --domain-type appDataContainer --domain-identifier com.github.cohalz.SimpleVJ --source Documents/diagnostics.log --destination diagnostics.log
```

## ディレクトリ構成

| パス | 中身 |
|---|---|
| `SimpleVJ/` | アプリ本体のソースコード |
| `SimpleVJTests/` | ユニットテスト（Swift Testing） |
| `SimpleVJ.xcodeproj/` | Xcode プロジェクト |

Info.plist はファイルを置かず、ビルド設定（`INFOPLIST_KEY_*`）から生成している。フォトライブラリ利用の説明文などはターゲットの Build Settings で変える。
