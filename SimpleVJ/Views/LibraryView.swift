import PhotosUI
import SwiftUI

/// 素材ライブラリの一覧。カメラロールからの追加、文字・ロゴの素材の追加・編集、
/// タップで読み込み先（デッキ A・B かオーバーレイ）への読み込み、ドラッグでデッキ・オーバーレイへの読み込み、長押しメニューからの削除ができる。
struct LibraryView: View {
    let store: LibraryStore
    let decks: DeckController
    let overlay: OverlayLayers
    @State private var pickerSelection: [PhotosPickerItem] = []
    /// 開いている文字の編集画面
    @State private var textEditing: TextEditing?
    /// 開いているロゴの編集画面
    @State private var logoEditing: MediaItem?
    /// 開いている音の波形の設定画面
    @State private var waveformEditing: MediaItem?
    /// 開いている名札の編集画面
    @State private var nameTagEditing: NameTagEditing?
    /// 開いているジェネレーターの設定画面
    @State private var generatorEditing: MediaItem?
    /// Apple の画像生成画面を開いているか
    @State private var showsImagePlayground = false
    /// この iPad で画像生成が使えるか
    @State private var supportsImagePlayground = false
    /// 言葉で動画を作る画面を開いているか
    @State private var showsAIGenerator = false
    /// 言葉でプログラムを書かせる画面を開いているか
    @State private var showsAIShader = false
    /// 開いているプログラムの設定画面
    @State private var shaderEditing: MediaItem?

    private let columns = [GridItem(.adaptive(minimum: 120, maximum: 180), spacing: 8)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if store.items.isEmpty {
                emptyMessage
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(store.items) { item in
                            LibraryCell(item: item, store: store)
                                .onTapGesture {
                                    // 読み込み先（デッキ A・B かオーバーレイ）に入れる
                                    let target = decks.loadTarget
                                    Task { await MaterialLoader.load(item, url: store.url(for: item), into: target, decks: decks, overlay: overlay) }
                                }
                                // デッキやオーバーレイの上までドラッグして落としても入る（素材の ID を渡す）
                                .draggable(item.id.uuidString)
                                .contextMenu {
                                    ForEach(DeckID.allCases) { deck in
                                        Button {
                                            Task { await decks.load(item, url: store.url(for: item), into: deck) }
                                        } label: {
                                            Label("デッキ \(deck.rawValue) に読み込む", systemImage: "play.rectangle")
                                        }
                                    }
                                    ForEach(0..<OverlayLayer.count, id: \.self) { layer in
                                        Button {
                                            Task { await overlay.load(item, url: store.url(for: item), into: layer) }
                                        } label: {
                                            Label("レイヤー \(layer + 1) に読み込む", systemImage: "square.2.layers.3d.top.filled")
                                        }
                                    }
                                    if item.kind == .text {
                                        Button {
                                            textEditing = TextEditing(item: item)
                                        } label: {
                                            Label("文字を編集", systemImage: "character.cursor.ibeam")
                                        }
                                    }
                                    if item.kind == .shader {
                                        Button {
                                            shaderEditing = item
                                        } label: {
                                            Label("色とプログラムを見る", systemImage: "chevron.left.forwardslash.chevron.right")
                                        }
                                    }
                                    if item.kind == .generator {
                                        Button {
                                            generatorEditing = item
                                        } label: {
                                            Label("生成の設定", systemImage: "slider.horizontal.3")
                                        }
                                    }
                                    if item.kind == .waveform {
                                        Button {
                                            waveformEditing = item
                                        } label: {
                                            Label("波形の設定", systemImage: "waveform")
                                        }
                                    }
                                    if item.kind == .nameTag {
                                        Button {
                                            nameTagEditing = NameTagEditing(item: item)
                                        } label: {
                                            Label("名札を編集", systemImage: "person.crop.square")
                                        }
                                    }
                                    if item.kind == .logo {
                                        Button {
                                            logoEditing = item
                                        } label: {
                                            Label("ロゴを編集", systemImage: "paintbrush")
                                        }
                                    }
                                    Button(role: .destructive) {
                                        // 再生中のファイルを消さないよう、先にデッキから外す
                                        decks.ejectDecks(using: item)
                                        overlay.ejectIfUsing(item)
                                        store.delete(item)
                                    } label: {
                                        Label("ライブラリから削除", systemImage: "trash")
                                    }
                                }
                        }
                    }
                }
            }
        }
        .sheet(item: $textEditing) { editing in
            TextEditorView(initial: editing.item?.text ?? TextSpec(text: "")) { spec in
                saveText(spec, editing: editing)
            }
        }
        .sheet(item: $waveformEditing) { item in
            if let spec = item.waveform {
                WaveformEditorView(initial: spec) { updated in
                    saveWaveform(updated, item: item)
                }
            }
        }
        .sheet(item: $nameTagEditing) { editing in
            NameTagEditorView(
                store: store,
                initial: editing.item?.nameTag ?? NameTagSpec(name: ""),
                currentIcon: editing.item.flatMap { $0.fileName.isEmpty ? nil : store.url(for: $0) }
            ) { spec, icon in
                saveNameTag(spec, icon: icon, editing: editing)
            }
        }
        .sheet(item: $logoEditing) { item in
            LogoEditorView(initial: item.logo ?? LogoSpec()) { spec in
                saveLogo(spec, item: item)
            }
        }
        .sheet(item: $generatorEditing) { item in
            if let spec = item.generator {
                GeneratorEditorView(initial: spec) { updated in
                    saveGenerator(updated, item: item)
                }
            }
        }
        .modifier(ImagePlaygroundPresenter(isPresented: $showsImagePlayground) { url in
            Task {
                do {
                    try await store.importImage(copyingFrom: url)
                } catch {
                    store.errorMessage = "作った画像を取り込めませんでした: \(error.localizedDescription)"
                }
            }
        })
        .modifier(ImagePlaygroundAvailability(isSupported: $supportsImagePlayground))
        .sheet(isPresented: $showsAIGenerator) {
            AISceneView(designer: SceneDesigners.make()) { spec in
                store.addScene(spec)
            }
        }
        .sheet(isPresented: $showsAIShader) {
            AIShaderView(writer: ShaderWriters.make()) { spec in
                store.addShader(spec)
            }
        }
        .sheet(item: $shaderEditing) { item in
            if let spec = item.shader {
                ShaderEditorView(initial: spec) { updated in
                    saveShader(updated, item: item)
                }
            }
        }
        .onChange(of: pickerSelection) { _, selection in
            guard !selection.isEmpty else { return }
            pickerSelection = []
            Task { await store.importPicked(selection) }
        }
        .alert(
            "エラー",
            isPresented: Binding(
                get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } }
            ),
            presenting: store.errorMessage
        ) { _ in
            Button("OK") {}
        } message: { message in
            Text(message)
        }
    }

    private var header: some View {
        HStack {
            Text("ライブラリ")
                .font(.headline)
            Text("\(store.items.count) 件")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            if store.importingCount > 0 {
                ProgressView()
                Text("取り込み中（残り \(store.importingCount) 件）")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Menu {
                Button {
                    showsImagePlayground = true
                } label: {
                    Label(supportsImagePlayground ? "画像を作る" : "画像を作る（この iPad では使えません）", systemImage: "photo.badge.plus")
                }
                .disabled(!supportsImagePlayground)
                Button {
                    showsAIGenerator = true
                } label: {
                    Label("言葉で動画を作る", systemImage: "text.bubble")
                }
                Button {
                    showsAIShader = true
                } label: {
                    Label("言葉でプログラムを書かせる（実験）", systemImage: "chevron.left.forwardslash.chevron.right")
                }
            } label: {
                Label("AI で作る", systemImage: "sparkles")
            }
            Menu {
                Section("平面") {
                    ForEach(GeneratorPattern.allCases) { pattern in
                        Button {
                            store.addGenerator(pattern.defaultSpec)
                        } label: {
                            Label(pattern.displayName, systemImage: pattern.systemImage)
                        }
                    }
                }
                // 立体の見本は「プログラム」の素材として入る（色・背景は「色とプログラムを見る」で変えられる）
                Section("立体") {
                    ForEach(ShaderPresets.all, id: \.name) { preset in
                        Button {
                            store.addShader(preset)
                        } label: {
                            Label(preset.name, systemImage: "cube")
                        }
                    }
                }
                // マイクの音を波形にする（種類・色・感度は「波形の設定」で変えられる）
                Section("音") {
                    ForEach(WaveformStyle.allCases) { style in
                        Button {
                            store.addWaveform(WaveformSpec(style: style))
                        } label: {
                            Label(style.displayName, systemImage: style.systemImage)
                        }
                    }
                }
                // その場の映像。つながっているカメラだけを並べる
                Section("カメラ") {
                    let cameras = CameraCatalog.available()
                    if cameras.isEmpty {
                        Text("この iPad で使えるカメラがありません")
                    }
                    ForEach(cameras, id: \.self) { choice in
                        Button {
                            store.addCamera(CameraSpec(choice: choice))
                        } label: {
                            Label(choice.displayName, systemImage: "video")
                        }
                    }
                }
            } label: {
                Label("動画を生成", systemImage: "wand.and.stars")
            }
            Button {
                // 追加してすぐ色・大きさ・位置を選べるよう、編集画面を開く
                logoEditing = store.addLogo()
            } label: {
                Label("ロゴを追加", systemImage: "seal")
            }
            // 見出しの行に入りきらないので、名札は「文字を追加」のメニューにまとめる
            Menu {
                Button {
                    textEditing = TextEditing(item: nil)
                } label: {
                    Label("文字", systemImage: "textformat")
                }
                Button {
                    nameTagEditing = NameTagEditing(item: nil)
                } label: {
                    Label("名札（アイコンと名前）", systemImage: "person.crop.square")
                }
            } label: {
                Label("文字を追加", systemImage: "textformat")
            }
            PhotosPicker(
                selection: $pickerSelection,
                matching: .any(of: [.videos, .images]),
                // 書き出し直さずに元のファイルのまま受け取る（HEVC の変換待ちをなくす）
                preferredItemEncoding: .current
            ) {
                Label("カメラロールから追加", systemImage: "plus")
            }
        }
    }

    private var emptyMessage: some View {
        Text("「カメラロールから追加」で動画や画像を、「文字を追加」で文字を素材にします。")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 編集画面の「保存」。新しい文字は追加し、既存のものは直してデッキにも反映する。
    private func saveText(_ spec: TextSpec, editing: TextEditing) {
        guard let item = editing.item else {
            store.addText(spec)
            return
        }
        guard let updated = store.updateText(item.id, spec: spec) else { return }
        let url = store.url(for: updated)
        Task {
            await decks.reloadDecks(using: updated, url: url)
            await overlay.reload(using: updated, url: url)
        }
    }

    /// プログラムの設定画面の「保存」。直したらデッキとオーバーレイにも反映する
    private func saveShader(_ spec: ShaderSpec, item: MediaItem) {
        guard let updated = store.updateShader(item.id, spec: spec) else { return }
        let url = store.url(for: updated)
        Task {
            await decks.reloadDecks(using: updated, url: url)
            await overlay.reload(using: updated, url: url)
        }
    }

    /// ジェネレーターの設定画面の「保存」。直したらデッキとオーバーレイにも反映する
    private func saveGenerator(_ spec: GeneratorSpec, item: MediaItem) {
        guard let updated = store.updateGenerator(item.id, spec: spec) else { return }
        let url = store.url(for: updated)
        Task {
            await decks.reloadDecks(using: updated, url: url)
            await overlay.reload(using: updated, url: url)
        }
    }

    /// 音の波形の設定画面の「保存」。直したらデッキとオーバーレイにも反映する
    private func saveWaveform(_ spec: WaveformSpec, item: MediaItem) {
        guard let updated = store.updateWaveform(item.id, spec: spec) else { return }
        let url = store.url(for: updated)
        Task {
            await decks.reloadDecks(using: updated, url: url)
            await overlay.reload(using: updated, url: url)
        }
    }

    /// 名札の編集画面の「保存」。新しい名札は追加し、既存のものは直してデッキとオーバーレイにも反映する
    private func saveNameTag(_ spec: NameTagSpec, icon: NameTagIconChange, editing: NameTagEditing) {
        do {
            guard let item = editing.item else {
                let source: URL? = if case .copy(let url) = icon { url } else { nil }
                try store.addNameTag(spec, iconFrom: source)
                return
            }
            guard let updated = try store.updateNameTag(item.id, spec: spec, icon: icon) else { return }
            let url = store.url(for: updated)
            Task {
                await decks.reloadDecks(using: updated, url: url)
                await overlay.reload(using: updated, url: url)
            }
        } catch {
            store.errorMessage = "名札を保存できませんでした: \(error.localizedDescription)"
        }
    }

    /// ロゴの編集画面の「保存」。直したらデッキとオーバーレイにも反映する
    private func saveLogo(_ spec: LogoSpec, item: MediaItem) {
        guard let updated = store.updateLogo(item.id, spec: spec) else { return }
        let url = store.url(for: updated)
        Task {
            await decks.reloadDecks(using: updated, url: url)
            await overlay.reload(using: updated, url: url)
        }
    }
}

/// 文字の編集画面を開く対象（新しく追加するときは item が nil）
private struct TextEditing: Identifiable {
    let id = UUID()
    let item: MediaItem?
}

/// 名札の編集画面を開く対象（新しく追加するときは item が nil）
private struct NameTagEditing: Identifiable {
    let id = UUID()
    let item: MediaItem?
}

/// ライブラリの 1 マス
private struct LibraryCell: View {
    let item: MediaItem
    let store: LibraryStore
    @State private var thumbnail: UIImage?

    var body: some View {
        Color.gray.opacity(0.3)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                }
            }
            // 文字・ロゴの素材は右下に置くことがあるので、バッジは左上に出す
            .overlay(alignment: item.kind.hasFile ? .bottomTrailing : .topLeading) {
                badge
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay {
                // 文字・ロゴの素材は背景が黒く、一覧の背景と見分けにくいので枠を付ける
                if !item.kind.hasFile {
                    RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.25), lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 6))
            // 文字を直したらサムネイルも作り直すよう、素材の中身ごと見張る
            .task(id: item) {
                let image = await store.thumbnail(for: item)
                // 待っている間に文字が直されていたら、古いサムネイルは使わない
                guard !Task.isCancelled else { return }
                thumbnail = image
            }
            .accessibilityLabel(accessibilityName)
    }

    @ViewBuilder
    private var badge: some View {
        let text: String? = switch item.kind {
        case .video: item.duration.map(Self.format) ?? "動画"
        case .image: nil
        case .text: "文字"
        case .logo: "ロゴ"
        case .generator: item.generator?.pattern.displayName ?? "生成"
        case .scene: item.scene?.name ?? "シーン"
        case .shader: item.shader?.name ?? "プログラム"
        case .nameTag: "名札"
        case .camera: "カメラ"
        case .waveform: item.waveform?.style.displayName ?? "音の波形"
        }
        if let text {
            Text(text)
                .font(.caption2.monospacedDigit())
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 3))
                .foregroundStyle(.white)
                .padding(4)
        }
    }

    private var accessibilityName: String {
        switch item.kind {
        case .video: "動画"
        case .image: "画像"
        case .text: "文字: \(item.text?.text ?? "")"
        case .logo: "ロゴ"
        case .generator: "生成: \(item.generator?.pattern.displayName ?? "")"
        case .scene: "シーン: \(item.scene?.name ?? "")"
        case .shader: "プログラム: \(item.shader?.name ?? "")"
        case .nameTag: "名札: \(item.nameTag?.name ?? "")"
        case .camera: "カメラ: \(item.camera?.choice.displayName ?? "")"
        case .waveform: "音の波形: \(item.waveform?.style.displayName ?? "")"
        }
    }

    private static func format(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
