//
//  WorkshopPlayerView.swift
//  wallhaven
//
//  在 WKWebView 中用 webwallgl（MIT，WebGL2）渲染 Wallpaper Engine 壁纸。
//  播放页与壁纸文件都通过自定义协议 wewall://local/ 提供（同源，免 CORS）：
//    wewall://local/player/<file>        → App 内置的播放页与 webwallgl.global.min.js
//    wewall://local/items/<id>/<path>    → 已注册的本地壁纸文件夹
//

import AppKit
import Combine
import ImageIO
import SwiftUI
import WebKit

/// 桌面动态壁纸使用的播放视图（视频与工坊壁纸共用）
protocol LivePlaybackView: NSView {
    func play()
    func pause()
    func stop()
    func setVolume(_ volume: Double)
    /// 第一帧渲染完成（或加载失败）时回调，用于新旧壁纸无缝切换
    func whenReady(_ action: @escaping () -> Void)
    /// 当前显示的画面（退出 App 时定格为静态壁纸）
    func snapshot() async -> CGImage?
}

extension LoopingVideoNSView: LivePlaybackView {}

// MARK: - Scheme handler

final class WorkshopSchemeHandler: NSObject, WKURLSchemeHandler {
    static let shared = WorkshopSchemeHandler()
    static let scheme = "wewall"
    static let playerURL = URL(string: "\(scheme)://local/player/workshop-player.html")!

    private var folders: [String: URL] = [:]
    /// 进行中的请求；WebKit 取消后从这里移除，之后不能再回调
    private var activeTasks: [ObjectIdentifier: WKURLSchemeTask] = [:]

    func register(folder: URL, id: String) {
        folders[id] = folder.standardizedFileURL
    }

    static func baseURL(for id: String) -> String {
        "\(scheme)://local/items/\(id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id)"
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        activeTasks[taskID] = urlSchemeTask

        let request = urlSchemeTask.request
        guard let url = request.url, let fileURL = resolve(url) else {
            finish(taskID, url: request.url, result: nil)
            return
        }
        let isHead = request.httpMethod?.uppercased() == "HEAD"
        let range = request.value(forHTTPHeaderField: "Range")

        // 文件读取放到后台，大文件（scene.pkg 可达数百 MB）不阻塞主线程
        Task.detached(priority: .userInitiated) {
            let result = Self.read(fileURL, range: range, headOnly: isHead)
            await self.finish(taskID, url: url, result: result)
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        activeTasks[ObjectIdentifier(urlSchemeTask)] = nil
    }

    private func resolve(_ url: URL) -> URL? {
        let parts = url.path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        guard parts.count >= 2 else { return nil }

        switch parts[0] {
        case "player":
            let name = parts[1]
            return Bundle.main.url(forResource: name, withExtension: nil)
                ?? Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "WorkshopPlayer")
        case "items":
            guard let folder = folders[parts[1]] else { return nil }
            let relative = parts.dropFirst(2).joined(separator: "/")
            let fileURL = folder.appendingPathComponent(relative).standardizedFileURL
            // 防止 ../ 越出壁纸目录
            guard fileURL.path.hasPrefix(folder.path + "/") else { return nil }
            return fileURL
        default:
            return nil
        }
    }

    nonisolated private struct ReadResult: Sendable {
        let data: Data
        let totalSize: Int
        let rangeStart: Int?
        let rangeEnd: Int
    }

    nonisolated private static func read(_ url: URL, range: String?, headOnly: Bool) -> ReadResult? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let total = Int((try? handle.seekToEnd()) ?? 0)

        // 支持 Range 请求（<video> 需要）。<video> 一开始请求「bytes=0-」（到文件末尾），
        // 如果照单全收，几百 MB 的视频要整个读进内存才能开始播放；每次最多回 4 MB，
        // WebKit 会按需继续请求后面的部分，首帧几乎立即出来
        if let range, let match = range.firstMatch(of: /bytes=(\d*)-(\d*)/), total > 0 {
            let start = Int(match.1) ?? 0
            let chunk = 4 * 1024 * 1024
            let end = min(Int(match.2) ?? (total - 1), total - 1, start + chunk - 1)
            guard start <= end else { return nil }
            if headOnly { return ReadResult(data: Data(), totalSize: total, rangeStart: start, rangeEnd: end) }
            try? handle.seek(toOffset: UInt64(start))
            let data = (try? handle.read(upToCount: end - start + 1)) ?? Data()
            return ReadResult(data: data, totalSize: total, rangeStart: start, rangeEnd: end)
        }

        if headOnly { return ReadResult(data: Data(), totalSize: total, rangeStart: nil, rangeEnd: total - 1) }
        try? handle.seek(toOffset: 0)
        let data = (try? handle.readToEnd()) ?? Data()
        return ReadResult(data: data, totalSize: total, rangeStart: nil, rangeEnd: total - 1)
    }

    private func finish(_ taskID: ObjectIdentifier, url: URL?, result: ReadResult?) {
        // 任务已被 WebKit 取消时不能再回调，否则会崩溃
        guard let task = activeTasks.removeValue(forKey: taskID), let url else { return }

        var headers = [
            "Access-Control-Allow-Origin": "*",
            "Accept-Ranges": "bytes",
            "Cache-Control": "no-cache",
        ]
        guard let result else {
            headers["Content-Length"] = "0"
            let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: headers)!
            task.didReceive(response)
            task.didFinish()
            return
        }

        headers["Content-Type"] = Self.mimeType(for: url.pathExtension)
        let status: Int
        if let start = result.rangeStart {
            status = 206
            headers["Content-Range"] = "bytes \(start)-\(result.rangeEnd)/\(result.totalSize)"
            headers["Content-Length"] = String(result.rangeEnd - start + 1)
        } else {
            status = 200
            headers["Content-Length"] = String(result.totalSize)
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        task.didReceive(response)
        if !result.data.isEmpty { task.didReceive(result.data) }
        task.didFinish()
    }

    private static func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "html", "htm": "text/html; charset=utf-8"
        case "js", "mjs": "text/javascript; charset=utf-8"
        case "json": "application/json; charset=utf-8"
        case "css": "text/css; charset=utf-8"
        case "svg": "image/svg+xml"
        case "png": "image/png"
        case "jpg", "jpeg": "image/jpeg"
        case "gif": "image/gif"
        case "webp": "image/webp"
        case "mp4", "m4v": "video/mp4"
        case "webm": "video/webm"
        case "mov": "video/quicktime"
        case "mp3": "audio/mpeg"
        case "ogg": "audio/ogg"
        case "wav": "audio/wav"
        case "woff": "font/woff"
        case "woff2": "font/woff2"
        case "ttf": "font/ttf"
        case "otf": "font/otf"
        default: "application/octet-stream"
        }
    }
}

// MARK: - Player view

final class WorkshopPlayerNSView: NSView, LivePlaybackView {
    enum State: Equatable {
        case loading, ready, failed(String)
    }

    var onStateChange: ((State) -> Void)?
    private(set) var state: State = .loading {
        didSet {
            onStateChange?(state)
            if state != .loading {
                let callbacks = readyCallbacks
                readyCallbacks.removeAll()
                callbacks.forEach { $0() }
            }
        }
    }
    private var readyCallbacks: [() -> Void] = []

    func whenReady(_ action: @escaping () -> Void) {
        if state == .loading {
            readyCallbacks.append(action)
        } else {
            action()
        }
    }

    private let item: WorkshopItem
    private var fps: Int
    private let webView: WKWebView
    private let webStorage: WorkshopWebStorage
    private(set) var documentFrames: [WKFrameInfo] = []
    private(set) var runtimeErrors: [String] = []
    private var isPageLoaded = false
    private var wantsPlaying = true
    private var volume = 0.0
    private var lastPointerPush = Date.distantPast
    private let pausesWhenHidden: Bool
    private var isWindowVisible = false
    private var lastPlaybackState: Bool?
    private var isStopped = false
    private(set) var allowsInteraction = false
    private let navigationGuard = WorkshopNavigationGuard()
    private var colorObserver: AnyCancellable?
    private lazy var visibility = WindowVisibilityObserver { [weak self] visible in
        self?.isWindowVisible = visible
        self?.updatePlayback()
    }

    init(item: WorkshopItem, fps: Int = 30, tracksMouse: Bool = false, pausesWhenHidden: Bool = false,
         storage: WorkshopWebStorage? = nil) {
        self.item = item
        self.fps = fps
        self.pausesWhenHidden = pausesWhenHidden
        webStorage = storage ?? WorkshopWebStorage(scope: item.localFolder?.standardizedFileURL.path ?? item.id)

        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(WorkshopSchemeHandler.shared, forURLScheme: WorkshopSchemeHandler.scheme)
        config.mediaTypesRequiringUserActionForPlayback = []
        config.suppressesIncrementalRendering = true
        // Native 已按实际可见性暂停，避免 WebKit 再按 App 失焦自行挂起桌面网页。
        config.preferences.inactiveSchedulingPolicy = .none
        config.userContentController.addUserScript(WKUserScript(source: webStorage.script(),
            injectionTime: .atDocumentStart, forMainFrameOnly: false))
        webView = WallpaperWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        #if DEBUG
        webView.isInspectable = true
        #endif

        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor

        webView.autoresizingMask = [.width, .height]
        addSubview(webView)
        config.userContentController.add(WeakScriptMessageHandler(self), name: "host")
        webView.navigationDelegate = navigationGuard
        webView.uiDelegate = navigationGuard
        navigationGuard.owner = self

        if item.type == .scene {
            colorObserver = WallpaperColorStore.shared.changes.filter { $0.id == item.id }.sink { [weak self] change in
                MainActor.assumeIsolated { self?.applyColor(change.color) }
            }
        }

        if tracksMouse {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
        }

        if let folder = item.localFolder {
            WorkshopSchemeHandler.shared.register(folder: folder, id: item.id)
            webView.load(URLRequest(url: WorkshopSchemeHandler.playerURL))
        } else {
            state = .failed("壁纸尚未下载")
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        webView.frame = bounds
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if pausesWhenHidden && !isStopped { visibility.attach(to: window) }
    }

    /// 不拦截鼠标事件，让上层 SwiftUI 界面正常交互
    override func hitTest(_ point: NSPoint) -> NSView? {
        allowsInteraction ? super.hitTest(point) : nil
    }

    func setInteractionEnabled(_ enabled: Bool) {
        setInputMode(enabled ? .interacting : .passive)
    }

    /// desktop：留在桌面上直接接收鼠标，不抢键盘焦点
    func setInputMode(_ mode: WallpaperDesktopWindow.InputMode) {
        allowsInteraction = mode != .passive && item.type == .web && !isStopped
        if allowsInteraction && mode == .interacting { window?.makeFirstResponder(webView) }
    }

    func setQuality(_ quality: RenderQuality) {
        guard quality.fps != fps else { return }
        fps = quality.fps
        applyFrameRate()
    }

    /// 网页壁纸由注入的脚本限帧，场景由渲染器限帧
    private func applyFrameRate() {
        if item.type == .web {
            documentFrames.forEach(limitFrameRate)
        } else if isPageLoaded {
            call("__host.setFps(\(fps))")
        }
    }

    private func limitFrameRate(_ frame: WKFrameInfo) {
        webView.evaluateJavaScript("window.__scenaFrameLimit?.(\(fps))", in: frame, in: .page) { _ in }
    }

    private func applyColor(_ color: WallpaperColor) {
        if isPageLoaded { call("document.getElementById('wp').style.filter = '\(color.css)'") }
    }

    private var pointerButtons = 0

    /// 把桌面上的鼠标操作转成网页里的指针事件。x、y 是视图内的坐标（左上角为原点）
    func forwardPointer(_ type: DesktopPointerEvent.Kind, x: CGFloat, y: CGFloat, deltaX: CGFloat = 0, deltaY: CGFloat = 0) {
        guard isPageLoaded, !isStopped else { return }
        if item.type == .scene {
            // 移动由 pushPointer 推送，这里只处理按键
            guard type == .down || type == .up, bounds.width > 0, bounds.height > 0 else { return }
            pointerButtons = type == .down ? 1 : 0
            lastPointerPush = .distantPast
            pushPointer(u: x / bounds.width, v: y / bounds.height)
            return
        }
        guard item.type == .web else { return }
        let script = "window.__scenaPointer?.('\(type.rawValue)',\(Double(x)),\(Double(y)),\(Double(deltaX)),\(Double(deltaY)))"
        for frame in documentFrames {
            webView.evaluateJavaScript(script, in: frame, in: .page) { _ in }
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.width > 0, bounds.height > 0 else { return }
        pushPointer(u: point.x / bounds.width, v: 1 - point.y / bounds.height)
    }

    func play() {
        wantsPlaying = true
        updatePlayback()
    }

    func pause() {
        wantsPlaying = false
        updatePlayback()
    }

    private func updatePlayback() {
        guard !isStopped, isPageLoaded else { return }
        let playing = PreviewPlaybackPolicy.shouldPlay(wantsPlaying: wantsPlaying,
            isReady: state == .ready, isVisible: !pausesWhenHidden || isWindowVisible)
        guard playing != lastPlaybackState else { return }
        lastPlaybackState = playing
        call(playing ? "__host.resume()" : "__host.pause()")
        for frame in documentFrames { updateDocumentVisibility(frame, playing: playing) }
    }

    private func updateDocumentVisibility(_ frame: WKFrameInfo, playing: Bool) {
        webView.evaluateJavaScript("window.__scenaHostVisibility?.(\(playing))", in: frame, in: .page) { _ in }
    }

    func refreshViewport() {
        guard !isStopped else { return }
        webView.frame = bounds
        webView.needsLayout = true
        webView.layoutSubtreeIfNeeded()
        webView.setNeedsDisplay(webView.bounds)
        call("window.dispatchEvent(new Event('resize'))")
        lastPlaybackState = nil
        updatePlayback()
        refreshMedia()
    }

    /// 让各页面（含壁纸 iframe）重算视频画面层的位置，修正合成层与布局不一致造成的错位
    func refreshMedia() {
        for frame in documentFrames {
            webView.evaluateJavaScript("window.__scenaRefreshMedia?.()", in: frame, in: .page) { _ in }
        }
    }

    /// 优先读渲染画面的 canvas（原始分辨率）；WKWebView 截图拍不到 WebGL 和视频画面层，拍出来常是全透明
    func snapshot() async -> CGImage? {
        guard isPageLoaded else { return nil }
        if let dataURL = try? await evaluateJavaScript("window.__host && __host.frame ? __host.frame() : null") as? String,
           let comma = dataURL.firstIndex(of: ","),
           let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])),
           let source = CGImageSourceCreateWithData(data as CFData, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil).map({ item.type == .scene ? WallpaperColorStore.color(for: item.id).applied(to: $0) : $0 }) {
            return image
        }
        guard let image = try? await webView.takeSnapshot(configuration: nil) else { return nil }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    func setVolume(_ volume: Double) {
        self.volume = min(1, max(0, volume))
        call("__host.setVolume(\(self.volume))")
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        allowsInteraction = false
        visibility.stop()
        wantsPlaying = false
        call("__host.pause()")
        isPageLoaded = false
        readyCallbacks.removeAll()
        documentFrames.removeAll()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "host")
        colorObserver = nil
        webView.stopLoading()
        // 视图释放后 WebKit 仍会留着内容进程和里面的贴图（实测一张 4K 场景约 1 GB），直接结束它。
        // 没有公开接口；系统不提供这个方法时退回载入空白页
        let terminate = NSSelectorFromString("_killWebContentProcessAndResetState")
        if webView.responds(to: terminate) {
            webView.perform(terminate)
        } else {
            webView.loadHTMLString("", baseURL: nil)
        }
    }

    /// 归一化坐标（0..1，y 向下），30Hz 节流
    func pushPointer(u: CGFloat, v: CGFloat) {
        guard isPageLoaded, Date().timeIntervalSince(lastPointerPush) > 1.0 / 30 else { return }
        lastPointerPush = Date()
        call("__host.pointer(\(Double(u)),\(Double(v)),\(pointerButtons))")
    }

    fileprivate func handle(message: [String: Any], frame: WKFrameInfo) {
        guard !isStopped else { return }
        switch message["type"] as? String {
        case "webStorage":
            guard let scheme = frame.request.url?.scheme, ["wewall", "blob", "about"].contains(scheme) else { return }
            webStorage.apply(message)
        case "webDocumentReady":
            if documentFrames.count < 16 { documentFrames.append(frame) }
            updateDocumentVisibility(frame, playing: lastPlaybackState ?? wantsPlaying)
            if item.type == .web { limitFrameRate(frame) }
        case "webRuntimeError":
            if let error = message["message"] as? String {
                runtimeErrors.append(String(error.prefix(500)))
                if runtimeErrors.count > 20 { runtimeErrors.removeFirst() }
            }
        case "loaded":
            isPageLoaded = true
            if item.type == .scene { applyColor(WallpaperColorStore.color(for: item.id)) }
            let base = WorkshopSchemeHandler.baseURL(for: item.id)
            let properties = WorkshopPropertyStore.overrides(for: item.id) ?? "null"
            call("__host.load('\(base)', { fps: \(item.type == .web ? 60 : fps), volume: \(volume), properties: \(properties) })")
        case "ready":
            state = .ready
            call("__host.setVolume(\(volume))")
            // 加载过程中帧率可能变过
            applyFrameRate()
            lastPlaybackState = nil
            updatePlayback()
        case "error":
            state = .failed(message["message"] as? String ?? "渲染失败")
        default:
            onMessage?(message)
        }
    }

    /// 播放页发来的其他消息（烘焙录制的进度和数据）
    var onMessage: (([String: Any]) -> Void)?

    /// 在播放页里执行脚本（页面加载完成后）
    func evaluate(_ script: String) { call(script) }

    func evaluateJavaScript(_ script: String, in frame: WKFrameInfo? = nil) async throws -> Any? {
        try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript(script, in: frame, in: .page) { result in
                continuation.resume(with: result.map { $0 as Any? })
            }
        }
    }

    private func call(_ script: String) {
        guard isPageLoaded else { return }
        webView.evaluateJavaScript(script, completionHandler: nil)
    }
}

/// 桌面壁纸窗口不会成为键盘窗口（App 也不在前台），第一次点击也要交给网页，而不是只用来激活窗口
private final class WallpaperWebView: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 壁纸网页的跳转限制：页面只能在本地壁纸内容之间跳转，不能把桌面窗口带到外部网站。
/// 交互时用户点到的外部链接交给默认浏览器打开；壁纸内嵌的在线内容（天气、地图等 iframe）照常加载
nonisolated enum WorkshopNavigationPolicy {
    enum Decision: Equatable { case allow, cancel, openExternally(URL) }

    /// userActivated：用户点击链接 / 提交表单；canOpenExternally：当前处于网页交互模式；
    /// currentScheme：目标框架当前页面的协议（新建的 iframe 为空或 about）
    static func decide(url: URL?, isMainFrame: Bool, isNewWindow: Bool, userActivated: Bool,
                       canOpenExternally: Bool, currentScheme: String? = nil) -> Decision {
        guard let url, let scheme = url.scheme?.lowercased() else { return .cancel }
        let isWeb = scheme == "http" || scheme == "https"
        if isWeb && (userActivated || isNewWindow) {
            return canOpenExternally ? .openExternally(url) : .cancel
        }
        if isNewWindow { return .cancel }
        if ["wewall", "about", "blob", "data"].contains(scheme) { return .allow }
        // 壁纸自己的本地页面（wewall / blob）不能被脚本换成外部网站
        let current = currentScheme?.lowercased() ?? ""
        return isWeb && !isMainFrame && !["wewall", "blob"].contains(current) ? .allow : .cancel
    }
}

@MainActor
private final class WorkshopNavigationGuard: NSObject, WKNavigationDelegate, WKUIDelegate {
    weak var owner: WorkshopPlayerNSView?
    private var lastExternalOpen = Date.distantPast

    private func handle(_ action: WKNavigationAction, isNewWindow: Bool) -> Bool {
        let decision = WorkshopNavigationPolicy.decide(
            url: action.request.url, isMainFrame: action.targetFrame?.isMainFrame ?? false, isNewWindow: isNewWindow,
            userActivated: [.linkActivated, .formSubmitted].contains(action.navigationType),
            canOpenExternally: owner?.allowsInteraction == true,
            currentScheme: action.targetFrame?.request.url?.scheme)
        switch decision {
        case .allow:
            return true
        case .cancel:
            return false
        case .openExternally(let url):
            // 防止脚本借交互模式连续弹出浏览器
            if Date().timeIntervalSince(lastExternalOpen) > 1 {
                lastExternalOpen = Date()
                NSWorkspace.shared.open(url)
            }
            return false
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        decisionHandler(handle(navigationAction, isNewWindow: navigationAction.targetFrame == nil) ? .allow : .cancel)
    }

    /// target=_blank 和 window.open：不在 App 里开新窗口
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        _ = handle(navigationAction, isNewWindow: true)
        return nil
    }
}

/// WKUserContentController 会强引用 handler，用弱引用代理避免循环引用
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WorkshopPlayerNSView?

    init(_ target: WorkshopPlayerNSView) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        target?.handle(message: body, frame: message.frameInfo)
    }
}

/// SwiftUI 包装：App 内背景实时预览
struct WorkshopPlayerView: NSViewRepresentable {
    let item: WorkshopItem
    var onStateChange: (WorkshopPlayerNSView.State) -> Void = { _ in }

    final class Coordinator { var player: (any WorkshopRenderingView)? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        if let engine = SceneEngine.resources(for: item) {
            let view = ScenePlayerNSView(item: item, fps: 60, library: engine.library, assets: engine.assets, project: engine.project,
                                         tracksMouse: true, pausesWhenHidden: true)
            view.onStateChange = onStateChange
            context.coordinator.player = view
            return view
        }
        let view = WorkshopPlayerNSView(item: item, fps: 60, tracksMouse: true, pausesWhenHidden: true)
        view.onStateChange = onStateChange
        context.coordinator.player = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.player?.stop()
    }
}
