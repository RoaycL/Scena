//
//  WorkshopPropertiesView.swift
//  wallhaven
//
//  壁纸自定义属性面板。
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 信息面板里的「自定义」按钮；场景都能调色；其他壁纸没有可调选项时不显示
struct WorkshopPropertiesButton: View {
    let item: WorkshopItem
    @State private var properties: [WorkshopProperty] = []
    @State private var isPresented = false

    var body: some View {
        Group {
            if item.type == .scene || properties.contains(where: \.isEditable) {
                CircleIconButton(systemImage: "slider.horizontal.3", help: "自定义壁纸") { isPresented = true }
                    .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                        WorkshopPropertiesPanel(item: item, properties: properties)
                    }
            }
        }
        .task(id: item.localRevision) {
            guard let folder = item.localFolder else { properties = []; return }
            properties = await Task.detached { WorkshopProperty.load(from: folder) }.value
        }
    }
}

struct WorkshopPropertiesPanel: View {
    let item: WorkshopItem
    let properties: [WorkshopProperty]
    @ObservedObject private var store = WorkshopPropertyStore.shared
    @ObservedObject private var colors = WallpaperColorStore.shared

    var body: some View {
        let values = store.values(for: item.id)
        let color = colors.color(for: item.id)
        let rows = properties.count + (item.type == .scene ? 5 : 0)
        VStack(spacing: 0) {
            Form {
                if item.type == .scene {
                    Section("画面调色") {
                        colorSlider("亮度", \.brightness, color)
                        colorSlider("对比度", \.contrast, color)
                        colorSlider("饱和度", \.saturation, color)
                        colorSlider("色相", \.hue, color)
                    }
                }
                if !properties.isEmpty {
                    Section {
                        ForEach(properties) { property in
                            WorkshopPropertyRow(property: property, value: values[property.id] ?? property.defaultValue) {
                                store.set($0, for: property, of: item)
                            }
                        }
                    } header: {
                        if item.type == .scene { Text("壁纸选项") }
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Text("修改后自动应用").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("恢复默认") {
                    if !values.isEmpty { store.reset(item) }
                    colors.set(.neutral, for: item)
                }
                .disabled(values.isEmpty && color == .neutral)
            }
            .padding(12)
        }
        .frame(width: 400, height: min(520, 120 + CGFloat(rows) * 44))
    }

    /// 界面上以 0 为不变，范围 -80 到 100
    private func colorSlider(_ title: String, _ path: WritableKeyPath<WallpaperColor, Double>, _ color: WallpaperColor) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: Binding(get: { color[keyPath: path] }, set: { raw in
                    var next = color
                    // 靠近中间时吸附到不变
                    next[keyPath: path] = abs(raw - 50) < 1.5 ? 50 : raw.rounded()
                    colors.set(next, for: item)
                }), in: WallpaperColor.range)
                .frame(width: 140)
                .accessibilityLabel(title)
                Text(((color[keyPath: path] - 50) * 2).formatted(.number.precision(.fractionLength(0)).sign(strategy: .always(includingZero: false))))
                    .monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
            }
        }
    }
}

private struct WorkshopPropertyRow: View {
    let property: WorkshopProperty
    let value: WorkshopProperty.Value?
    let onChange: (WorkshopProperty.Value) -> Void

    var body: some View {
        switch property.kind {
        case .caption:
            Text(property.title).font(.callout).foregroundStyle(.secondary)
        case .toggle:
            Toggle(property.title, isOn: Binding(get: { value?.bool ?? false }, set: { onChange(.bool($0)) }))
        case .slider(let range, let step, let precision):
            let number = min(range.upperBound, max(range.lowerBound, value?.number ?? range.lowerBound))
            LabeledContent(property.title) {
                HStack {
                    Slider(value: Binding(get: { number }, set: { raw in
                        let snapped = step.map { range.lowerBound + ((raw - range.lowerBound) / $0).rounded() * $0 } ?? raw
                        onChange(.number(min(range.upperBound, snapped)))
                    }), in: range)
                    .frame(width: 140)
                    Text(number.formatted(.number.precision(.fractionLength(0...precision))))
                        .monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
                }
            }
        case .color:
            ColorPicker(property.title, selection: Binding(
                get: { Self.color(value?.string ?? "") },
                set: { if let text = Self.components($0) { onChange(.string(text)) } }
            ), supportsOpacity: false)
        case .choice(let options):
            Picker(property.title, selection: Binding(
                get: { options.firstIndex { $0.value == value } ?? options.firstIndex { $0.value.string == value?.string } ?? -1 },
                set: { if options.indices.contains($0) { onChange(options[$0].value) } }
            )) {
                ForEach(Array(options.enumerated()), id: \.offset) { Text($0.element.label).tag($0.offset) }
            }
        case .text:
            TextField(property.title, text: Binding(get: { value?.string ?? "" }, set: { onChange(.string($0)) }))
        case .image:
            LabeledContent(property.title) {
                Button(value.map { $0.string.isEmpty } ?? true ? "选择图片…" : URL(fileURLWithPath: value?.string ?? "").lastPathComponent) {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.png, .jpeg, .bmp, .tiff]
                    if panel.runModal() == .OK, let url = panel.url { onChange(.string(url.path)) }
                }
                .lineLimit(1)
            }
        }
    }

    /// Wallpaper Engine 的颜色是「r g b」，每项 0 到 1
    static func color(_ text: String) -> Color {
        let parts = text.split(separator: " ").compactMap { Double($0) }
        guard parts.count >= 3 else { return .white }
        return Color(.sRGB, red: parts[0], green: parts[1], blue: parts[2])
    }

    static func components(_ color: Color) -> String? {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        return [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
            .map { String(format: "%.5f", min(1, max(0, $0))) }.joined(separator: " ")
    }
}
