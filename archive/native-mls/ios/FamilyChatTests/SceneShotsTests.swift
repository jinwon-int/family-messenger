// 장면 촬영 — 지어낸 대화를 넣은 화면을 테마마다 PNG 로 남긴다. 맞고 틀림을 가리는 시험이 아니라 눈으로 볼 그림을 만드는 일이라
// 폴더를 준 실행에서만 돈다(CI `ios (scenes)` 작업이 `HANDE_SCENES_DIR` 를 주고 그림을 산출물로 올린다). 네트워크는 쓰지 않는다.
// 장면은 Scenes/ShotScenes.swift, 대화는 Scenes/ShotTalks.swift. 웹의 같은 도구는 web/hande/tools/shoot.mjs.
import SwiftUI
import XCTest
@testable import FamilyChat

@MainActor
final class SceneShotsTests: XCTestCase {
    func testNight() async throws { try await shoot(.night, prefix: "night") }
    func testDay() async throws { try await shoot(.day, prefix: "day") }
    func testSun() async throws { try await shoot(.sun, prefix: "sun") }

    /// 시스템 글자 크기를 키운 한 벌.
    func testLargeText() async throws {
        _ = try outputFolder()
        var size: DynamicTypeSize?
        _ = try await ShotCamera.take(ShotScreen(view: AnyView(TextSizeProbe { size = $0 })), light: false, large: true)
        XCTAssertEqual(size, DynamicTypeSize.accessibility2, "키운 글자 크기가 SwiftUI 화면까지 가지 않았다")
        try await shoot(.night, prefix: "large", large: true)
    }

    private func outputFolder() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["HANDE_SCENES_DIR"], !path.isEmpty else {
            throw XCTSkip("장면 촬영은 HANDE_SCENES_DIR 를 준 실행에서만 한다")
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func shoot(_ mode: HandeThemeMode, prefix: String, large: Bool = false) async throws {
        let folder = try outputFolder()
        ShotClock.begin()
        XCTAssertEqual(Strings.messageTime(ShotClock.at(17, 5)), "오후 5:05", "시각 글이 옮긴 시간대를 따르지 않는다")
        XCTAssertEqual(Calendar.current.component(.hour, from: Date()), 17, "달력이 옮긴 시간대를 따르지 않는다")

        let defaults = UserDefaults.standard, key = HandeThemeMode.storageKey, saved = defaults.string(forKey: key)
        defaults.set(mode.rawValue, forKey: key)
        defer { if let saved { defaults.set(saved, forKey: key) } else { defaults.removeObject(forKey: key) } }
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(true) }
        await ShotPictures.warmLinkCard()

        for shot in ShotScenes.all where !large || shot.large {
            let started = Date()
            do {
                let screen = try await shot.open(mode)
                let photo = try await ShotCamera.take(screen, height: shot.height, light: mode != .night, large: large)
                try photo.png.write(to: folder.appendingPathComponent("\(prefix)-\(shot.name).png"))
                print("[scene] \(prefix)-\(shot.name) \(Int(photo.size.width))x\(Int(photo.size.height)) colors=\(photo.colors) corner=\(photo.corner)"
                    + String(format: " %.1fs", Date().timeIntervalSince(started)))
                XCTAssertGreaterThan(photo.colors, 3, "\(prefix)-\(shot.name): 빈 그림")
            } catch {
                XCTFail("\(prefix)-\(shot.name): \(error)")   // 하나가 안 되어도 나머지는 찍는다
            }
        }
    }
}

/// 화면이 받은 글자 크기를 알려 주는 빈 뷰.
private struct TextSizeProbe: View {
    @Environment(\.dynamicTypeSize) private var size
    let seen: (DynamicTypeSize) -> Void
    var body: some View { Color.clear.onAppear { seen(size) } }
}
