// 장면을 창에 띄워 그림으로 찍는다(SceneShotsTests). 앱과 같은 화면 크기 · 안전 영역 · 글자 크기로 그린다.
import SwiftUI
import UIKit

/// 창에 띄울 화면과, 띄운 뒤에 할 일(방 열기 · 위로 올리기).
struct ShotScreen {
    let view: AnyView
    var then: (@MainActor (UIWindow) async throws -> Void)?
}

struct ShotPhoto {
    let png: Data
    let size: CGSize
    /// 줄여서 뽑아 본 색의 수. 비었거나 검게 나온 그림을 가려낸다.
    let colors: Int
    /// 왼쪽 위 화소(`#RRGGBB`) — 어느 테마로 그렸는지 로그에서 바로 보인다.
    let corner: String
}

@MainActor
enum ShotCamera {
    enum Failure: Error { case noScene, notDrawn, noPixels }

    /// 키운 글자 크기(본문이 약 두 배).
    static let largeText = UIContentSizeCategory.accessibilityLarge

    static func wait(_ seconds: Double) async throws { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    /// `height` 가 있으면 그만큼 긴 화면에 그려 스크롤 아래까지 담는다. 없으면 폰 화면 그대로.
    static func take(_ screen: ShotScreen, height: CGFloat? = nil, light: Bool, large: Bool = false) async throws -> ShotPhoto {
        let scene = try await activeScene()
        let phone = scene.screen.bounds.size
        let window: UIWindow = height == nil ? UIWindow(windowScene: scene) : TallWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: phone.width, height: height ?? phone.height)
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)   // 앱의 자기 창 위에
        window.overrideUserInterfaceStyle = light ? .light : .dark
        if large, #available(iOS 17.0, *) { window.traitOverrides.preferredContentSizeCategory = largeText }
        window.rootViewController = UIHostingController(rootView: screen.view)
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await wait(1.2)
        if let then = screen.then {
            try await then(window)
            try await wait(0.8)
        }
        return try draw(window)
    }

    private static func activeScene() async throws -> UIWindowScene {
        for _ in 0..<60 {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            if let scene = scenes.first(where: { $0.activationState == .foregroundActive }) { return scene }
            try await wait(0.25)
        }
        throw Failure.noScene
    }

    private static func draw(_ window: UIWindow) throws -> ShotPhoto {
        let bounds = window.bounds
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        format.preferredRange = .standard
        var drawn = false
        // 재질(흐림 · 유리)까지 담으려면 화면에 뜬 창을 그대로 옮겨야 한다. `layer.render` 는 이것을 빠뜨린다.
        let image = UIGraphicsImageRenderer(size: bounds.size, format: format).image { _ in
            drawn = window.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        guard drawn else { throw Failure.notDrawn }
        guard let png = image.pngData(), let seen = sample(image) else { throw Failure.noPixels }
        return ShotPhoto(png: png, size: bounds.size, colors: seen.colors, corner: seen.corner)
    }

    private static func sample(_ image: UIImage) -> (colors: Int, corner: String)? {
        guard let source = image.cgImage else { return nil }
        let side = 64
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let copied = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .none
            context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard copied else { return nil }
        var seen = Set<UInt32>()
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let red = UInt32(pixels[index]), green = UInt32(pixels[index + 1]), blue = UInt32(pixels[index + 2])
            seen.insert(red << 16 | green << 8 | blue)
        }
        return (seen.count, String(format: "#%02X%02X%02X", pixels[0], pixels[1], pixels[2]))
    }
}

/// 화면보다 긴 그림을 찍는 창. 시스템은 화면 밖으로 나간 길이만큼 아래 안전 영역을 늘리므로 아이폰의 값으로 고정한다.
private final class TallWindow: UIWindow {
    override var safeAreaInsets: UIEdgeInsets { UIEdgeInsets(top: 68, left: 0, bottom: 34, right: 0) }
}
