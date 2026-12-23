//
//  WorkshopProperties.swift
//  wallhaven
//
//  工坊壁纸作者提供的可调选项（project.json 的 general.properties）和用户改过的值。
//  只保存和默认值不同的项；两种场景渲染器和网页壁纸共用。
//

import Combine
import Foundation

nonisolated struct WorkshopProperty: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case toggle
        case slider(range: ClosedRange<Double>, step: Double?, precision: Int)
        case color
        case choice([Option])
        case text
        case image
        /// 只有说明文字，没有值
        case caption
    }

    struct Option: Equatable, Sendable { let label: String; let value: Value }

    enum Value: Equatable, Sendable {
        case bool(Bool), number(Double), string(String)

        init?(json: Any?) {
            switch json {
            case let number as NSNumber:
                self = CFGetTypeID(number) == CFBooleanGetTypeID() ? .bool(number.boolValue) : .number(number.doubleValue)
            case let string as String: self = .string(string)
            default: return nil
            }
        }

        var json: Any {
            switch self {
            case .bool(let value): value
            case .number(let value): value
            case .string(let value): value
            }
        }

        var bool: Bool {
            switch self {
            case .bool(let value): value
            case .number(let value): value != 0
            case .string(let value): ["1", "true"].contains(value.lowercased())
            }
        }

        var number: Double? {
            switch self {
            case .bool(let value): value ? 1 : 0
            case .number(let value): value
            case .string(let value): Double(value)
            }
        }

        var string: String {
            switch self {
            case .bool(let value): value ? "true" : "false"
            case .number(let value): value.formatted(.number.grouping(.never))
            case .string(let value): value
            }
        }
    }

    let id: String
    let title: String
    let kind: Kind
    let defaultValue: Value?

    var isEditable: Bool { kind != .caption }

    static func load(from folder: URL) -> [WorkshopProperty] {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("project.json")),
              let project = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let general = project["general"] as? [String: Any] else { return [] }
        return parse(general)
    }

    static func parse(_ general: [String: Any]) -> [WorkshopProperty] {
        guard let raw = general["properties"] as? [String: Any] else { return [] }
        let tables = general["localization"] as? [String: Any]
        let words = ["zh-chs", "zh-cht", "en-us"].compactMap { tables?[$0] as? [String: Any] }
        func title(_ text: String?) -> String {
            let text = text ?? ""
            if text == "ui_browse_properties_scheme_color" { return "主题颜色" }
            return plainText(words.lazy.compactMap { $0[text] as? String }.first ?? text)
        }
        let entries = raw.compactMap { key, value in (value as? [String: Any]).map { (key, $0) } }
        func order(_ entry: [String: Any]) -> Double {
            ((entry["order"] ?? entry["index"]) as? NSNumber)?.doubleValue ?? .greatestFiniteMagnitude
        }
        return entries.sorted { (order($0.1), $0.0) < (order($1.1), $1.0) }.compactMap { key, entry in
            let value = Value(json: entry["value"])
            let kind: Kind
            switch (entry["type"] as? String)?.lowercased() {
            case "bool": kind = .toggle
            case "slider":
                let low = (entry["min"] as? NSNumber)?.doubleValue ?? 0
                let high = (entry["max"] as? NSNumber)?.doubleValue ?? 100
                guard low < high else { return nil }
                let step = (entry["step"] as? NSNumber)?.doubleValue
                let fraction = (entry["fraction"] as? Bool) ?? false
                let precision = (entry["precision"] as? NSNumber)?.intValue ?? (fraction ? 2 : 0)
                kind = .slider(range: low...high, step: step.flatMap { $0 > 0 && $0 <= high - low ? $0 : nil },
                               precision: min(4, max(0, precision)))
            case "color": kind = .color
            case "combo":
                let options = (entry["options"] as? [[String: Any]] ?? []).compactMap { option in
                    Value(json: option["value"]).map { Option(label: title(option["label"] as? String), value: $0) }
                }
                guard !options.isEmpty else { return nil }
                kind = .choice(options)
            case "textinput": kind = .text
            case "scenetexture", "texture": kind = .image
            case "text", "group": kind = .caption
            default: return nil
            }
            let name = title(entry["text"] as? String)
            if kind == .caption, name.isEmpty { return nil }
            return WorkshopProperty(id: key, title: name.isEmpty ? key : name, kind: kind, defaultValue: value)
        }
    }

    /// 标题里常带 HTML（链接、图片、字号），只留文字
    static func plainText(_ html: String) -> String {
        var text = html.replacingOccurrences(of: "<br\\s*/?>", with: " ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
        for (entity, character) in ["&nbsp;": " ", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&amp;": "&"] {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

final class WorkshopPropertyStore: ObservableObject {
    static let shared = WorkshopPropertyStore()

    /// 每次改动后变化，预览据此重新加载
    @Published private(set) var revisions: [String: Int] = [:]
    private var pending: [String: Task<Void, Never>] = [:]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private nonisolated static func key(_ id: String) -> String { "workshopProperties.\(id)" }

    /// 改过的值，JSON 对象（键已排序，可当作签名比较）；没有改过时为 nil
    nonisolated static func overrides(for id: String, defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: key(id))
    }

    func values(for id: String) -> [String: WorkshopProperty.Value] {
        guard let text = Self.overrides(for: id, defaults: defaults),
              let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return [:] }
        return object.compactMapValues { WorkshopProperty.Value(json: $0) }
    }

    func set(_ value: WorkshopProperty.Value, for property: WorkshopProperty, of item: WorkshopItem) {
        var values = values(for: item.id)
        values[property.id] = value == property.defaultValue ? nil : value
        save(values, for: item)
    }

    func reset(_ item: WorkshopItem) { save([:], for: item) }

    private func save(_ values: [String: WorkshopProperty.Value], for item: WorkshopItem) {
        if values.isEmpty {
            defaults.removeObject(forKey: Self.key(item.id))
        } else if let data = try? JSONSerialization.data(withJSONObject: values.mapValues(\.json), options: .sortedKeys) {
            defaults.set(String(decoding: data, as: UTF8.self), forKey: Self.key(item.id))
        }
        objectWillChange.send()
        // 拖动滑块时连续变化，停下来再重新加载
        pending[item.id]?.cancel()
        pending[item.id] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            pending[item.id] = nil
            revisions[item.id, default: 0] += 1
            LiveWallpaperController.shared.propertiesChanged(item)
        }
    }
}
