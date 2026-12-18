import CoreImage
import Foundation
import os
import Testing
@testable import SimpleVJ

/// 撮影の偽物。始めた・止めた記録を残し、テストから好きなコマを送れる
private final class FakeCapture: CameraCapturing, @unchecked Sendable {
    struct Started: Equatable {
        let choice: CameraChoice
        let longSide: CGFloat
    }

    private let lock = OSAllocatedUnfairLock(initialState: (started: [Started](), stops: 0, handler: Optional<@Sendable (CIImage) -> Void>.none))
    var missing: Set<CameraChoice> = []

    var started: [Started] { lock.withLock { $0.started } }
    var stops: Int { lock.withLock { $0.stops } }

    func start(_ choice: CameraChoice, longSide: CGFloat, onFrame: @escaping @Sendable (CIImage) -> Void) throws {
        if missing.contains(choice) { throw CameraError.notFound(choice.displayName) }
        lock.withLock {
            $0.started.append(Started(choice: choice, longSide: longSide))
            $0.handler = onFrame
        }
    }

    func stop() {
        lock.withLock {
            $0.stops += 1
            $0.handler = nil
        }
    }

    func send(_ color: CIColor) {
        let image = CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 36))
        lock.withLock { $0.handler }?(image)
    }
}

struct CameraHubTests {
    @Test("同じカメラを 2 か所で使っても撮影は 1 つ。1 か所外しても止めず、全部外すと止める")
    func sharesOneCapture() throws {
        let capture = FakeCapture()
        let hub = CameraHub(capture: capture)
        var deck: CameraSource? = try CameraSource.open(CameraSpec(choice: .back), maxLongSide: 1280, hubWithoutPermissionCheck: hub)
        var layer: CameraSource? = try CameraSource.open(CameraSpec(choice: .back), maxLongSide: 1280, hubWithoutPermissionCheck: hub)
        #expect(capture.started.count == 1)
        #expect(hub.activeChoice == .back)

        capture.send(CIColor(red: 1, green: 0, blue: 0))
        #expect(deck?.frame(at: 0) != nil)
        #expect(layer?.frame(at: 0) != nil, "2 か所とも同じコマを使う")

        deck = nil
        #expect(capture.stops == 0)
        #expect(hub.activeChoice == .back)
        layer = nil
        #expect(capture.stops == 1)
        #expect(hub.activeChoice == nil)
        _ = (deck, layer)
    }

    @Test("別のカメラが選ばれたらそちらに切り替え、外すと前のカメラに戻る")
    func switchesToLatest() throws {
        let capture = FakeCapture()
        let hub = CameraHub(capture: capture)
        let back = try CameraSource.open(CameraSpec(choice: .back), maxLongSide: 1280, hubWithoutPermissionCheck: hub)
        capture.send(CIColor(red: 0, green: 0, blue: 1))
        var front: CameraSource? = try CameraSource.open(CameraSpec(choice: .front), maxLongSide: 1280, hubWithoutPermissionCheck: hub)
        #expect(capture.started.map(\.choice) == [.back, .front])
        #expect(back.frame(at: 0) != nil, "切り替わっても、前のカメラの最後のコマは出す")
        #expect(front?.frame(at: 0) == nil, "撮れる前は何も返さない")

        front = nil
        #expect(capture.started.map(\.choice) == [.back, .front, .back])
        _ = front
    }

    @Test("同じカメラを使う予約のうち、いちばん大きい解像度で撮る")
    func usesLargestSize() throws {
        let capture = FakeCapture()
        let hub = CameraHub(capture: capture)
        let small = try CameraSource.open(CameraSpec(choice: .back), maxLongSide: 1280, hubWithoutPermissionCheck: hub)
        var large: CameraSource? = try CameraSource.open(CameraSpec(choice: .back), maxLongSide: 1920, hubWithoutPermissionCheck: hub)
        #expect(capture.started.map(\.longSide) == [1280, 1920])
        large = nil
        #expect(capture.started.map(\.longSide) == [1280, 1920, 1280])
        _ = (small, large)
    }

    @Test("カメラが見つからないときは分かるエラーを出し、予約を残さない")
    func missingCamera() throws {
        let capture = FakeCapture()
        let external = CameraChoice.external(id: "x", name: "外付けカメラ X")
        capture.missing = [external]
        let hub = CameraHub(capture: capture)
        #expect(throws: CameraError.notFound("外付けカメラ X")) {
            try CameraSource.open(CameraSpec(choice: external), maxLongSide: 1280, hubWithoutPermissionCheck: hub)
        }
        #expect(hub.activeChoice == nil)
        #expect(CameraError.notFound("外付けカメラ X").errorDescription?.contains("外付けカメラ X") == true)
    }

    @Test("アプリが裏に回ると止め、戻ると撮り直す。最後のコマは残す")
    func suspendAndResume() throws {
        let capture = FakeCapture()
        let hub = CameraHub(capture: capture)
        let source = try CameraSource.open(CameraSpec(choice: .front), maxLongSide: 1280, hubWithoutPermissionCheck: hub)
        capture.send(CIColor(red: 0, green: 1, blue: 0))
        hub.suspend()
        #expect(capture.stops == 1)
        #expect(source.frame(at: 0) != nil)
        hub.resume()
        #expect(capture.started.count == 2)
    }

    @Test("前のカメラだけ左右を反転する")
    func mirroring() {
        #expect(CameraChoice.front.isMirrored)
        #expect(!CameraChoice.back.isMirrored)
        #expect(!CameraChoice.external(id: "a", name: "b").isMirrored)
    }
}

@MainActor
struct CameraLibraryTests {
    @Test("カメラの素材を保存して読み直せる（外付けは ID と名前も残る）")
    func roundTrip() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let store = LibraryStore(directories: temp.libraryDirectories)
        let external = CameraSpec(choice: .external(id: "usb-1", name: "USB カメラ"))
        let a = store.addCamera(CameraSpec(choice: .front))
        let b = store.addCamera(external)
        let reloaded = LibraryStore(directories: temp.libraryDirectories)
        #expect(reloaded.items.first { $0.id == a.id }?.camera == CameraSpec(choice: .front))
        #expect(reloaded.items.first { $0.id == b.id }?.camera == external)
    }

    @Test("カメラの素材のサムネイルは、カメラを起こさずに描く")
    func thumbnail() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let store = LibraryStore(directories: temp.libraryDirectories)
        let item = store.addCamera(CameraSpec(choice: .back))
        #expect(await store.thumbnail(for: item) != nil)
        #expect(CameraHub.shared.activeChoice == nil)
    }

    @Test("カメラの素材の削除で、メディアのフォルダーは消えない")
    func delete() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let store = LibraryStore(directories: temp.libraryDirectories)
        store.delete(store.addCamera(CameraSpec(choice: .back)))
        #expect(FileManager.default.fileExists(atPath: temp.libraryDirectories.media.path(percentEncoded: false)))
    }
}
