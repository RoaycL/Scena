//
//  ScenePlayerView.swift
//  wallhaven
//
//  用原生 Metal 引擎播放场景壁纸。引擎画不了、出错或迟迟没有第一帧时，
//  在原位换成 WebGL 渲染器，外面的窗口和控制器不需要知道换过。
//

import AppKit
import Combine
import QuartzCore

/// 实时渲染的工坊壁纸（WebGL 或原生引擎），区别于播放视频
protocol WorkshopRenderingView: LivePlaybackView {
    var state: WorkshopPlayerNSView.State { get }
    func pushPointer(u: CGFloat, v: CGFloat)
    /// 桌面上的鼠标操作。x、y 是视图内的坐标（左上角为原点）
    func forwardPointer(_ type: DesktopPointerEvent.Kind, x: CGFloat, y: CGFloat, deltaX: CGFloat, deltaY: CGFloat)
    func setInputMode(_ mode: WallpaperDesktopWindow.InputMode)
    func refreshViewport()
    /// 播放中调整帧率和渲染尺寸，不重新加载
    func setQuality(_ quality: RenderQuality)
}

nonisolated struct RenderQuality: Equatable {
    var fps: Int
    /// 渲染尺寸的倍数，只有原生引擎支持
    var scale = 1.0

    /// 电池供电、低电量模式或过热时使用
    var reduced: RenderQuality { RenderQuality(fps: min(fps, 15), scale: min(scale, 0.7)) }
}

extension WorkshopPlayerNSView: WorkshopRenderingView {}

enum SceneEngine {
    static let enabledKey = "sceneEngine.enabled"
    static let displayResolutionKey = "sceneEngine.displayResolution"
    static let compressTexturesKey = "sceneEngine.compressTextures"

    /// 对整个进程生效的引擎选项；正在播放的场景会在重新加载时采用
    static func applyOptions(to library: SceneEngineLibrary) {
        library.setSceneResolution(DesktopSettings.bool(displayResolutionKey, default: true) ? 1 : 0)
        library.setTextureCompression(DesktopSettings.bool(compressTexturesKey, default: false))
    }

    /// 这台 Mac 和这个安装包能用原生引擎
    static var isSupported: Bool { SceneEngineLibrary.shared != nil }

    /// 现在播放这个条目应该用的引擎和共享资源；不满足条件时为 nil，使用 WebGL
    static func resources(for item: WorkshopItem) -> (library: SceneEngineLibrary, assets: URL, project: URL)? {
        guard item.type == .scene, DesktopSettings.bool(enabledKey, default: true),
              let library = SceneEngineLibrary.shared, let assets = SceneEngineAssets.shared.folder,
              let project = item.localFolder?.appendingPathComponent("project.json"),
              FileManager.default.fileExists(atPath: project.path) else { return nil }
        return (library, assets, project)
    }
}

/// 和引擎的 owe_user_options 内存布局一致：字段顺序和类型不能改
nonisolated struct SceneUserOptions {
    var colorEnabled: Bool
    var brightness, contrast, saturation, hue: Float
    var lut: UnsafePointer<CChar>?
    var lutStrength: Float = 100
    var flipHorizontal = false
    var mouseParallax = true
    var playbackRate: Float = 100

    init(_ color: WallpaperColor) {
        colorEnabled = color != .neutral
        brightness = Float(color.brightness)
        contrast = Float(color.contrast)
        saturation = Float(color.saturation)
        hue = Float(color.hue)
    }
}

final class ScenePlayerNSView: NSView, WorkshopRenderingView {
    private(set) var state: WorkshopPlayerNSView.State = .loading {
        didSet {
            guard state != oldValue else { return }
            onStateChange?(state)
            guard state != .loading else { return }
            let callbacks = readyCallbacks
            readyCallbacks.removeAll()
            callbacks.forEach { $0() }
        }
    }
    /// 换成 WebGL 的原因；仍在用原生引擎时为 nil
    private(set) var fallbackReason: String?
    var onStateChange: ((WorkshopPlayerNSView.State) -> Void)?

    private let item: WorkshopItem
    private var quality: RenderQuality
    private let library: SceneEngineLibrary
    private let assets: URL
    private let project: URL
    private var handle: SceneEngineLibrary.Handle?
    private var metalLayer: CAMetalLayer?
    private var fallback: WorkshopPlayerNSView?
    private var colorObserver: AnyCancellable?
    private var readyCallbacks: [() -> Void] = []
    private var wantsPlaying = true
    private var volume = 0.0
    private var isStopped = false
    private var started = false
    private let pausesWhenHidden: Bool
    private let fallsBack: Bool
    private var isWindowVisible = false
    private var usesAudio = false
    private lazy var visibility = WindowVisibilityObserver { [weak self] visible in
        self?.isWindowVisible = visible
        self?.applyPlayback()
    }

    /// fallsBack 为 false 时引擎画不了就直接失败，不换 WebGL（转为视频时由外面决定）
    init(item: WorkshopItem, fps: Int, library: SceneEngineLibrary, assets: URL, project: URL,
         tracksMouse: Bool = false, pausesWhenHidden: Bool = false, fallsBack: Bool = true) {
        self.pausesWhenHidden = pausesWhenHidden
        self.fallsBack = fallsBack
        self.item = item
        self.quality = RenderQuality(fps: fps)
        self.library = library
        self.assets = assets
        self.project = project
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        colorObserver = WallpaperColorStore.shared.changes.filter { $0.id == item.id }.sink { [weak self] change in
            MainActor.assumeIsolated { _ = self?.applyColor(change.color) }
        }
        if tracksMouse {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - 鼠标

    private var inputMode: WallpaperDesktopWindow.InputMode = .passive
    private lazy var respondsToClicks = item.respondsToClicks

    /// 直接接收鼠标时由这个视图处理，再交给当前的渲染器
    override func hitTest(_ point: NSPoint) -> NSView? {
        inputMode != .passive && respondsToClicks && !isStopped ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { forward(.down, event) }
    override func mouseUp(with event: NSEvent) { forward(.up, event) }

    private func forward(_ kind: DesktopPointerEvent.Kind, _ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        forwardPointer(kind, x: point.x, y: bounds.height - point.y)
    }

    func setInputMode(_ mode: WallpaperDesktopWindow.InputMode) {
        inputMode = mode
        fallback?.setInputMode(mode)
    }

    /// 移动由控制器的 pushPointer 统一推送（视差效果在窗口上方也要跟随），这里只处理按键
    func forwardPointer(_ type: DesktopPointerEvent.Kind, x: CGFloat, y: CGFloat, deltaX: CGFloat = 0, deltaY: CGFloat = 0) {
        if let fallback { return fallback.forwardPointer(type, x: x, y: y, deltaX: deltaX, deltaY: deltaY) }
        guard let handle, type == .down || type == .up, bounds.width > 0, bounds.height > 0 else { return }
        pushPointer(u: x / bounds.width, v: y / bounds.height)
        _ = library.mouseButton(handle, 0, type == .down)
    }

    func refreshViewport() { fallback?.refreshViewport() }

    func whenReady(_ action: @escaping () -> Void) {
        if state == .loading { readyCallbacks.append(action) } else { action() }
    }

    // MARK: - 尺寸

    override func layout() {
        super.layout()
        fallback?.frame = bounds
        updateSurface()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if pausesWhenHidden && !isStopped { visibility.attach(to: window) }
        updateSurface()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateSurface()
    }

    /// 尺寸确定后才启动引擎；之后尺寸或缩放变化时重新配置画面，不重新加载场景
    private func updateSurface() {
        guard !isStopped, fallback == nil, let window, bounds.width >= 1, bounds.height >= 1 else { return }
        let scale = window.backingScaleFactor
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        guard started else {
            started = true
            if let error = start(size: size, scale: scale) { useFallback(error) }
            return
        }
        guard let handle, let metalLayer, metalLayer.drawableSize != size || metalLayer.contentsScale != scale else { return }
        guard library.beginReconfigure(handle) == 0 else { return useFallback(library.lastError) }
        place(metalLayer, size: size, scale: scale)
        let status = library.finishReconfigure(handle, Unmanaged.passUnretained(metalLayer).toOpaque(),
                                               UInt32(size.width), UInt32(size.height), 0, 0, scale)
        if status != 0 { useFallback(library.lastError) }
    }

    private func place(_ metal: CAMetalLayer, size: CGSize, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metal.frame = bounds
        metal.contentsScale = scale
        metal.drawableSize = size
        CATransaction.commit()
    }

    // MARK: - 引擎

    /// 返回 nil 表示已启动，否则为失败原因
    private func start(size: CGSize, scale: CGFloat) -> String? {
        guard let device = MTLCreateSystemDefaultDevice() else { return "Metal 不可用" }
        SceneEngine.applyOptions(to: library)
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.roayc.wallhaven/SceneShaders/\(item.id)", isDirectory: true)
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)

        let metal = CAMetalLayer()
        metal.device = device
        metal.pixelFormat = .bgra8Unorm
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.framebufferOnly = false
        metal.isOpaque = false
        place(metal, size: size, scale: scale)
        layer?.addSublayer(metal)
        metalLayer = metal
        CATransaction.flush()

        var created: SceneEngineLibrary.Handle?
        guard library.new(&created) == 0, let handle = created else { return library.lastError }
        self.handle = handle
        guard library.initialize(handle) == 0,
              library.allowHDR(handle, false) == 0,
              library.initMetal(handle, Unmanaged.passUnretained(metal).toOpaque(),
                                UInt32(size.width), UInt32(size.height), 0, 0, scale) == 0,
              library.setBool(handle, library.audioResponse, UserDefaults.standard.bool(forKey: SystemAudioTap.enabledKey)) == 0,
              observe(handle),
              applyColor(WallpaperColorStore.color(for: item.id)),
              library.applyConfig(handle, project.path, assets.path, cache.path, UInt32(quality.fps), false,
                                  Float(volume), volume == 0, false, WorkshopPropertyStore.overrides(for: item.id)) == 0,
              library.setBool(handle, library.mediaIntegration, false) == 0,
              library.setInt(handle, library.scalingMode, Self.fillScaling) == 0 else { return library.lastError }

        // 引擎读不了场景时不会通知，3 秒没有画面就在后台查原因
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.diagnoseSlowStart() }
        // 大场景首次要编译着色器，实测有的要将近 30 秒；再久就不等了
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            guard let self, self.state == .loading, self.fallback == nil else { return }
            self.useFallback("90 秒内没有渲染出画面")
        }
        return nil
    }

    private func diagnoseSlowStart() {
        guard !isStopped, state == .loading, fallback == nil else { return }
        let (library, project, assets) = (library, project, assets)
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let problem = library.loadProblem(project: project, assets: assets) else { return }
            await self?.fallBackIfStillLoading(problem)
        }
    }

    private func fallBackIfStillLoading(_ reason: String) {
        if state == .loading { useFallback(reason) }
    }

    /// 等比填满屏幕，和 WebGL 渲染器一致
    private static let fillScaling: Int32 = 3

    private final class SignalBox {
        let fire: @Sendable (Bool) -> Void
        init(_ fire: @escaping @Sendable (Bool) -> Void) { self.fire = fire }
    }

    /// 回调来自渲染线程，转到主线程处理
    private func observe(_ handle: SceneEngineLibrary.Handle) -> Bool {
        let fire: SceneEngineLibrary.Signal = { pointer in
            guard let pointer else { return }
            Unmanaged<SignalBox>.fromOpaque(pointer).takeUnretainedValue().fire(true)
        }
        let flag: SceneEngineLibrary.Flag = { pointer, value in
            guard let pointer else { return }
            Unmanaged<SignalBox>.fromOpaque(pointer).takeUnretainedValue().fire(value)
        }
        let drop: SceneEngineLibrary.Signal = { pointer in
            if let pointer { Unmanaged<SignalBox>.fromOpaque(pointer).release() }
        }
        func box(_ action: @escaping @MainActor (ScenePlayerNSView, Bool) -> Void) -> UnsafeMutableRawPointer {
            Unmanaged.passRetained(SignalBox { [weak self] value in
                Task { @MainActor [weak self] in if let self { action(self, value) } }
            }).toOpaque()
        }
        let first = box { player, _ in player.firstFrameArrived() }
        guard library.onFirstFrame(handle, fire, first, drop) == 0 else { drop(first); return false }
        let failed = box { player, _ in player.checkFailure() }
        guard library.onRenderFailure(handle, fire, failed, drop) == 0 else { drop(failed); return false }
        let audio = box { player, needed in player.usesAudio = needed; player.applyPlayback() }
        guard library.onAudioRequirement(handle, flag, audio, drop) == 0 else { drop(audio); return false }
        return true
    }

    private func firstFrameArrived() {
        guard !isStopped, handle != nil else { return }
        // 画不了的场景也会报第一帧（引擎放的是预览图）
        checkFailure()
        guard fallback == nil else { return }
        state = .ready
        applyQuality()
        applyPlayback()
    }

    private func checkFailure() {
        guard !isStopped, let handle, let reason = library.failure(of: handle) else { return }
        useFallback(reason)
    }

    private func useFallback(_ reason: String) {
        guard !isStopped, fallback == nil else { return }
        NSLog("Scena 场景引擎：条目 %@ 改用 WebGL（%@）", item.id, reason)
        fallbackReason = reason
        releaseEngine()
        guard fallsBack else { state = .failed(reason); return }
        let player = WorkshopPlayerNSView(item: item, fps: quality.fps, pausesWhenHidden: pausesWhenHidden)
        fallback = player
        player.frame = bounds
        player.autoresizingMask = [.width, .height]
        player.onStateChange = { [weak self] state in
            guard let self, !self.isStopped else { return }
            self.state = state
        }
        addSubview(player)
        player.setInputMode(inputMode)
        player.setVolume(volume)
        wantsPlaying ? player.play() : player.pause()
    }

    private func releaseEngine() {
        stopCapture()
        usesAudio = false
        SystemAudioTap.shared.setNeeded(false, by: self, library: library)
        if let handle {
            _ = library.beginReconfigure(handle)
            _ = library.shutdown(handle)
            _ = library.delete(handle)
        }
        handle = nil
        metalLayer?.removeFromSuperlayer()
        metalLayer = nil
    }

    // MARK: - 播放

    func play() { wantsPlaying = true; applyPlayback() }
    func pause() { wantsPlaying = false; applyPlayback() }

    private func applyPlayback() {
        if let fallback { wantsPlaying ? fallback.play() : fallback.pause(); return }
        // 第一帧出来之前不暂停，否则窗口一直等不到画面
        guard let handle, state == .ready else { return }
        let playing = PreviewPlaybackPolicy.shouldPlay(wantsPlaying: wantsPlaying, isReady: true,
                                                       isVisible: !pausesWhenHidden || isWindowVisible)
        _ = library.setPaused(handle, !playing)
        SystemAudioTap.shared.setNeeded(playing && usesAudio && UserDefaults.standard.bool(forKey: SystemAudioTap.enabledKey),
                                        by: self, library: library)
    }

    func setQuality(_ quality: RenderQuality) {
        guard quality != self.quality else { return }
        self.quality = quality
        fallback?.setQuality(quality)
        applyQuality()
    }

    private func applyQuality() {
        guard let handle, state == .ready else { return }
        _ = library.setTargetFPS(handle, UInt32(quality.fps))
        _ = library.setRenderScale(handle, quality.scale)
    }

    /// 滑块变化实时生效；从「不变」改成有变化（或反过来）时引擎会自己重新加载一次场景。
    /// 换成网页渲染器后由它自己处理
    private func applyColor(_ color: WallpaperColor) -> Bool {
        guard let handle else { return true }
        var options = SceneUserOptions(color)
        return library.setUserOptions(handle, &options) == 0
    }

    func setVolume(_ volume: Double) {
        self.volume = min(1, max(0, volume))
        fallback?.setVolume(self.volume)
        guard let handle else { return }
        _ = library.setVolume(handle, Float(self.volume))
        _ = library.setMuted(handle, self.volume == 0)
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.width > 0, bounds.height > 0 else { return }
        pushPointer(u: point.x / bounds.width, v: 1 - point.y / bounds.height)
    }

    /// 归一化坐标（0..1，y 向下）
    func pushPointer(u: CGFloat, v: CGFloat) {
        if let fallback { return fallback.pushPointer(u: u, v: v) }
        guard let handle, state == .ready else { return }
        _ = library.mouseEnter(handle, true)
        _ = library.mouseInput(handle, u, v)
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        colorObserver = nil
        readyCallbacks.removeAll()
        visibility.stop()
        releaseEngine()
        fallback?.stop()
    }

    // MARK: - 截图

    private static let frameRequest = Notification.Name("WallpaperMachine.requestDesktopPoster")
    private static let frameReady = Notification.Name("WallpaperMachine.desktopPosterReady")

    /// 向引擎要一帧原始像素（通知名和字段由引擎规定）；2 秒内没有回应时返回 nil
    func snapshot() async -> CGImage? {
        if let fallback { return await fallback.snapshot() }
        guard let metalLayer, state == .ready else { return nil }
        let token = UUID().uuidString
        return await withCheckedContinuation { continuation in
            let request = FrameRequest(continuation)
            request.observer = NotificationCenter.default.addObserver(forName: Self.frameReady, object: metalLayer, queue: .main) { note in
                guard note.userInfo?["context"] as? String == token else { return }
                let image = Self.image(from: note.userInfo)
                MainActor.assumeIsolated { request.finish(image) }
            }
            NotificationCenter.default.post(name: Self.frameRequest, object: metalLayer, userInfo: ["context": token])
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { request.finish(nil) }
        }
    }

    // MARK: - 连续取帧

    private var captureObserver: NSObjectProtocol?
    private var captureTimer: Timer?

    /// 每秒向引擎要 rate 帧，到达后交给 handler；不等上一帧回来就请求下一帧
    func startCapture(rate: Double, handler: @escaping (SceneFrame, CFTimeInterval) -> Void) {
        guard let metalLayer, captureTimer == nil else { return }
        captureObserver = NotificationCenter.default.addObserver(forName: Self.frameReady, object: metalLayer, queue: .main) { note in
            guard note.userInfo?["context"] as? String == "capture", let frame = SceneFrame(info: note.userInfo) else { return }
            let time = CACurrentMediaTime()
            MainActor.assumeIsolated { handler(frame, time) }
        }
        let timer = Timer(timeInterval: 1 / rate, repeats: true) { _ in
            NotificationCenter.default.post(name: Self.frameRequest, object: metalLayer, userInfo: ["context": "capture"])
        }
        RunLoop.main.add(timer, forMode: .common)
        captureTimer = timer
    }

    func stopCapture() {
        captureTimer?.invalidate()
        captureTimer = nil
        if let captureObserver { NotificationCenter.default.removeObserver(captureObserver) }
        captureObserver = nil
    }

    private final class FrameRequest {
        private var continuation: CheckedContinuation<CGImage?, Never>?
        var observer: NSObjectProtocol?
        init(_ continuation: CheckedContinuation<CGImage?, Never>) { self.continuation = continuation }
        func finish(_ image: CGImage?) {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            continuation?.resume(returning: image)
            continuation = nil
        }
    }

    nonisolated static func image(from info: [AnyHashable: Any]?) -> CGImage? {
        guard let pixels = info?["pixels"] as? Data, let width = info?["width"] as? Int, let height = info?["height"] as? Int,
              let bgra = info?["bgra"] as? Bool, width > 0, height > 0, pixels.count >= width * height * 4,
              let provider = CGDataProvider(data: pixels as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let layout = bgra
            ? CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)
            : CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: space, bitmapInfo: layout, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
