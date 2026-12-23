//
//  SceneEngineAssets.swift
//  wallhaven
//
//  场景壁纸引用的共享着色器和材质（Wallpaper Engine 自带的 assets）。
//  版权属于 Wallpaper Engine，不随 Scena 分发：用用户自己的账号从 Steam 下载，或指定已有的安装。
//

import Combine
import Foundation

final class SceneEngineAssets: ObservableObject {
    static let shared = SceneEngineAssets()

    enum State: Equatable {
        case missing, ready
        case downloading(received: Int64, total: Int64)
        case failed(String)
    }

    @Published private(set) var state: State = .missing
    private let downloader = SteamContentDownloader()
    private var task: Task<Void, Never>?

    private init() { refresh() }

    /// 用户指定的 assets 文件夹
    private static let chosenKey = "sceneEngine.assetsPath"
    private static let folderName = "SceneAssets"

    /// 设置了存储位置时放在同一块盘上，否则放在应用支持目录
    private var root: URL {
        if let root = StorageManager.shared.rootURL { return root.appendingPathComponent(Self.folderName, isDirectory: true) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("wallhaven/\(Self.folderName)", isDirectory: true)
    }

    /// 可用的 assets 文件夹；没有或不完整时为 nil
    var folder: URL? {
        let chosen = UserDefaults.standard.string(forKey: Self.chosenKey).map { URL(fileURLWithPath: $0, isDirectory: true) }
        let downloaded = root.appendingPathComponent("scene-assets/assets", isDirectory: true)
        return [chosen, downloaded].compactMap { $0 }.first(where: Self.isComplete)
    }

    /// 场景都要用到的基本着色器和材质在不在；不代表每个场景都能渲染
    nonisolated static func isComplete(_ folder: URL) -> Bool {
        ["shaders/genericimage2.vert", "shaders/genericimage2.frag", "materials/util/effectpassthrough.json"].allSatisfy {
            let values = try? folder.appendingPathComponent($0).resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            return values?.isRegularFile == true && (values?.fileSize ?? 0) > 0
        }
    }

    func refresh() {
        guard task == nil else { return }
        state = folder == nil ? .missing : .ready
    }

    /// 用户选择的文件夹：assets 本身，或包含它的 Wallpaper Engine 安装目录
    func choose(_ url: URL) -> Bool {
        guard let match = [url, url.appendingPathComponent("assets", isDirectory: true)].first(where: Self.isComplete) else { return false }
        UserDefaults.standard.set(match.path, forKey: Self.chosenKey)
        refresh()
        return true
    }

    func download() {
        guard task == nil else { return }
        state = .downloading(received: 0, total: 0)
        task = Task {
            var failure: String?
            do {
                try StorageManager.shared.ensureAvailable()
                guard let access = await SteamAccountSession.shared.contentCredential() else { throw SteamContentError.signedOut }
                try await downloader.downloadSceneAssets(credential: access.credential, loginID: max(1, access.loginID &+ 1),
                                                         contentRoot: root, stagingRoot: root.appendingPathComponent(".staging", isDirectory: true)) {
                    [weak self] received, total in self?.state = .downloading(received: received, total: total)
                }
                if folder == nil { failure = "下载的共享资源不完整，请重试。" }
            } catch is CancellationError {
            } catch {
                failure = Task.isCancelled ? nil : error.localizedDescription
            }
            task = nil
            refresh()
            if let failure { state = .failed(failure) }
        }
    }

    func cancel() {
        task?.cancel()
        downloader.cancelAll()
    }
}
