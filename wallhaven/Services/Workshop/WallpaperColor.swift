//
//  WallpaperColor.swift
//  wallhaven
//
//  场景壁纸的画面调色：亮度、对比度、饱和度、色相。每张壁纸单独保存，拖动时实时生效。
//  原生引擎用 Wallpaper Engine 自己的调色着色器；网页渲染器用效果接近的 CSS 滤镜。
//

import Combine
import CoreImage
import Foundation

/// 每项 0 到 100，50 为不变（和 Wallpaper Engine 的数值一致）
nonisolated struct WallpaperColor: Codable, Equatable, Sendable {
    var brightness = 50.0
    var contrast = 50.0
    var saturation = 50.0
    var hue = 50.0

    static let neutral = WallpaperColor()
    static let range = 10.0...100.0

    // Wallpaper Engine 的换算：亮度平方，对比度和饱和度开方，色相为 -0.5 到 0.5 圈
    var brightnessFactor: Double { pow(brightness / 50, 2) }
    var contrastFactor: Double { sqrt(contrast / 50) }
    var saturationFactor: Double { sqrt(saturation / 50) }
    var hueTurns: Double { hue / 100 - 0.5 }

    var css: String {
        guard self != .neutral else { return "" }
        return String(format: "contrast(%.4f) hue-rotate(%.4fturn) saturate(%.4f) brightness(%.4f)",
                      contrastFactor, hueTurns, saturationFactor, brightnessFactor)
    }

    /// 网页渲染器的截图不含 CSS 滤镜，存成封面前补上
    func applied(to image: CGImage) -> CGImage {
        guard self != .neutral else { return image }
        let scale = brightnessFactor
        let output = CIImage(cgImage: image, options: [.colorSpace: NSNull()])
            .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: contrastFactor, kCIInputSaturationKey: saturationFactor])
            .applyingFilter("CIHueAdjust", parameters: [kCIInputAngleKey: hueTurns * 2 * .pi])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: scale, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: scale, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: scale, w: 0),
            ])
        // 在 sRGB 数值上直接计算，和 CSS 一致
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let result = context.createCGImage(output, from: rect) else { return image }
        return result.copy(colorSpace: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!) ?? result
    }
}

final class WallpaperColorStore: ObservableObject {
    static let shared = WallpaperColorStore()

    /// 正在显示这张壁纸的播放器（桌面和 App 内预览）收到后立即应用
    let changes = PassthroughSubject<(id: String, color: WallpaperColor), Never>()
    private let defaults: UserDefaults
    private var pending: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private nonisolated static func key(_ id: String) -> String { "wallpaperColor.\(id)" }

    nonisolated static func color(for id: String, defaults: UserDefaults = .standard) -> WallpaperColor {
        defaults.data(forKey: key(id)).flatMap { try? JSONDecoder().decode(WallpaperColor.self, from: $0) } ?? .neutral
    }

    func color(for id: String) -> WallpaperColor { Self.color(for: id, defaults: defaults) }

    func set(_ color: WallpaperColor, for item: WorkshopItem) {
        guard color != self.color(for: item.id) else { return }
        if color == .neutral {
            defaults.removeObject(forKey: Self.key(item.id))
        } else if let data = try? JSONEncoder().encode(color) {
            defaults.set(data, forKey: Self.key(item.id))
        }
        objectWillChange.send()
        changes.send((item.id, color))
        // 停下来再更新桌面封面；正在播放转成的视频时也在这时换回实时渲染
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            LiveWallpaperController.shared.colorChanged(item)
        }
    }
}

/// 影响画面的个人设置（作者提供的选项和调色）的签名：转成的视频和封面据此判断是否过期。都没改过时为 nil
nonisolated enum WallpaperAppearance {
    static func signature(for id: String, defaults: UserDefaults = .standard) -> String? {
        let options = WorkshopPropertyStore.overrides(for: id, defaults: defaults)
        let color = WallpaperColorStore.color(for: id, defaults: defaults)
        guard color != .neutral else { return options }
        return (options ?? "") + "|" + color.css
    }
}
