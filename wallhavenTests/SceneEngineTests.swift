import AppKit
import AVFoundation
import Combine
import XCTest
@testable import wallhaven

@MainActor
final class SceneEngineTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SceneEngineTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func write(_ path: String, _ text: String) throws {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func testAssetsNeedEveryBaseFileWithContent() throws {
        XCTAssertFalse(SceneEngineAssets.isComplete(folder))
        try write("shaders/genericimage2.vert", "a")
        try write("shaders/genericimage2.frag", "b")
        XCTAssertFalse(SceneEngineAssets.isComplete(folder))
        try write("materials/util/effectpassthrough.json", "")
        XCTAssertFalse(SceneEngineAssets.isComplete(folder), "空文件不算完整")
        try write("materials/util/effectpassthrough.json", "{}")
        XCTAssertTrue(SceneEngineAssets.isComplete(folder))
    }

    func testFrameImageKeepsChannelOrderAndRejectsShortData() throws {
        let info: [AnyHashable: Any] = ["pixels": Data([0, 0, 255, 255]), "width": 1, "height": 1, "bgra": true]
        let image = try XCTUnwrap(ScenePlayerNSView.image(from: info))
        let color = try XCTUnwrap(NSBitmapImageRep(cgImage: image).colorAt(x: 0, y: 0))
        XCTAssertGreaterThan(color.redComponent, 0.9)
        XCTAssertLessThan(color.blueComponent, 0.1)
        XCTAssertNil(ScenePlayerNSView.image(from: ["pixels": Data([0]), "width": 1, "height": 1, "bgra": true]))
    }

    func testMissingLibraryIsUnavailable() {
        XCTAssertNil(SceneEngineLibrary(url: folder.appendingPathComponent("none.dylib")))
    }

    /// 引擎画不了的场景要换成 WebGL，并且停止后不留下引擎
    func testUnreadableSceneFallsBackToWebGL() throws {
        let library = try XCTUnwrap(SceneEngineLibrary.shared, "安装包里应当有场景引擎")
        try write("project.json", #"{"type":"scene","file":"scene.json","title":"broken"}"#)
        let item = try XCTUnwrap(WorkshopItem.load(from: folder))
        let player = ScenePlayerNSView(item: item, fps: 30, library: library, assets: folder,
                                       project: folder.appendingPathComponent("project.json"))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 180), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        player.frame = NSRect(x: 0, y: 0, width: 320, height: 180)
        window.contentView = player
        player.layoutSubtreeIfNeeded()
        let done = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in MainActor.assumeIsolated { player.fallbackReason != nil } }, object: nil)
        wait(for: [done], timeout: 15)
        print("fallback reason:", player.fallbackReason ?? "-")
        player.stop()
        window.close()
    }

    // MARK: - 实际渲染

    /// 只有背景色的最小场景，不需要 Wallpaper Engine 的共享资源
    private func solidScene(_ color: String = "1 0 0") throws -> WorkshopItem {
        try write("project.json", #"{"type":"scene","file":"scene.json","title":"solid","general":{"properties":{}}}"#)
        try write("scene.json", """
        {"camera":{"center":"0 0 0","eye":"0 0 1","up":"0 1 0"},
         "general":{"clearcolor":"\(color)","clearenabled":true,"orthogonalprojection":{"width":640,"height":360},
                    "ambientcolor":"0.3 0.3 0.3","skylightcolor":"0.3 0.3 0.3","cameraparallax":false},
         "objects":[],"version":1}
        """)
        return try XCTUnwrap(WorkshopItem.load(from: folder))
    }

    private func show(_ item: WorkshopItem, body: (ScenePlayerNSView) async throws -> Void) async throws {
        let library = try XCTUnwrap(SceneEngineLibrary.shared)
        let player = ScenePlayerNSView(item: item, fps: 60, library: library, assets: folder,
                                       project: folder.appendingPathComponent("project.json"), fallsBack: false)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 360), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.contentView = player
        window.orderFrontRegardless()
        player.layoutSubtreeIfNeeded()
        defer { player.stop(); window.close() }
        for _ in 0..<150 where player.state == .loading { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(player.state, .ready, player.fallbackReason ?? "")
        try await body(player)
    }

    func testEngineRendersSnapshotAndRecordsVideo() async throws {
        let video = folder.appendingPathComponent("out.mp4")
        try await show(try solidScene()) { player in
            let image = await player.snapshot()
            let color = try XCTUnwrap(NSBitmapImageRep(cgImage: try XCTUnwrap(image)).colorAt(x: 20, y: 20))
            print("scene color:", color)
            XCTAssertGreaterThan(color.redComponent, 0.9)
            XCTAssertLessThan(color.greenComponent, 0.1)

            let recorder = try SceneRecorder(output: video)
            let (frames, continuation) = AsyncStream.makeStream(of: (SceneFrame, CFTimeInterval).self, bufferingPolicy: .bufferingNewest(3))
            player.startCapture(rate: 30) { continuation.yield(($0, $1)) }
            Task { try? await Task.sleep(for: .seconds(3)); continuation.finish() }
            var start: CFTimeInterval?
            for await (frame, time) in frames {
                let origin = start ?? time
                start = origin
                _ = try await recorder.append(frame, at: time - origin)
            }
            player.stopCapture()
            print("captured frames in 3s:", recorder.frameCount)
            XCTAssertGreaterThanOrEqual(recorder.frameCount, 45)
            try await recorder.finish()
        }
        let duration = try await AVURLAsset(url: video).load(.duration).seconds
        XCTAssertGreaterThan(duration, 2)
    }

    /// 桌面上的点按要能运行图层的点击脚本；点在图层外面没有反应
    func testClickReachesSceneScript() async throws {
        _ = try solidScene("0 0 1")
        try write("models/box.json", #"{"material":"materials/box.json","width":100,"height":100}"#)
        try write("materials/box.json", #"{"passes":[{"shader":"box","blending":"translucent","cullmode":"nocull","depthtest":"disabled","depthwrite":"disabled"}]}"#)
        try write("shaders/box.vert", """
        uniform mat4 g_ModelViewProjectionMatrix;
        attribute vec3 a_Position;
        void main() { gl_Position = mul(vec4(a_Position, 1.0), g_ModelViewProjectionMatrix); }
        """)
        try write("shaders/box.frag", "void main() { gl_FragColor = vec4(1.0, 0.0, 0.0, 1.0); }")
        try write("scene.json", #"""
        {"camera":{"center":"0 0 0","eye":"0 0 1","up":"0 1 0"},
         "general":{"clearcolor":"0 0 1","clearenabled":true,"orthogonalprojection":{"width":640,"height":360},
                    "ambientcolor":"0.3 0.3 0.3","skylightcolor":"0.3 0.3 0.3","cameraparallax":false},
         "objects":[{"id":1,"name":"box","image":"models/box.json","origin":"560 300 0","scale":"1 1 1","angles":"0 0 0","size":"100 100",
                     "visible":{"value":true,"script":"'use strict';\nexport function cursorClick(event) { thisLayer.origin = new Vec3(100, 100, 0); }"}}],
         "version":1}
        """#)
        let item = try XCTUnwrap(WorkshopItem.load(from: folder))
        XCTAssertTrue(item.isInteractive)
        try await show(item) { player in
            func isRed(_ x: Int, _ y: Int) async throws -> Bool {
                let image = await player.snapshot()
                let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(image))
                let color = try XCTUnwrap(bitmap.colorAt(x: x * bitmap.pixelsWide / 640, y: y * bitmap.pixelsHigh / 360))
                return color.redComponent > 0.9
            }
            @MainActor func click(_ x: CGFloat, _ y: CGFloat) async throws {
                player.forwardPointer(.down, x: x, y: y)
                try await Task.sleep(for: .milliseconds(80))
                player.forwardPointer(.up, x: x, y: y)
                try await Task.sleep(for: .milliseconds(700))
            }
            try await Task.sleep(for: .seconds(2))
            let before = try await isRed(560, 60)
            XCTAssertTrue(before)
            try await click(300, 180)
            let missed = try await isRed(560, 60)
            XCTAssertTrue(missed)
            try await click(560, 60)
            let moved = try await isRed(100, 260), left = try await isRed(560, 60)
            XCTAssertTrue(moved)
            XCTAssertFalse(left)

            // 只有直接接收鼠标时才拦截点按
            XCTAssertNil(player.hitTest(NSPoint(x: 10, y: 10)))
            player.setInputMode(.desktop)
            XCTAssertNotNil(player.hitTest(NSPoint(x: 10, y: 10)))
        }
    }

    func testSceneWithoutClickScriptStaysPassive() async throws {
        let item = try solidScene()
        XCTAssertFalse(item.isInteractive)
        try await show(item) { player in
            player.setInputMode(.desktop)
            XCTAssertNil(player.hitTest(NSPoint(x: 10, y: 10)))
        }
    }

    func testReducedQualityKeepsPicture() async throws {
        XCTAssertEqual(RenderQuality(fps: 60).reduced, RenderQuality(fps: 15, scale: 0.7))
        XCTAssertFalse(AutoPauseMonitor.isStrained(battery: false, lowPower: false, thermal: .fair))
        XCTAssertTrue(AutoPauseMonitor.isStrained(battery: true, lowPower: false, thermal: .nominal))
        XCTAssertTrue(AutoPauseMonitor.isStrained(battery: false, lowPower: true, thermal: .nominal))
        XCTAssertTrue(AutoPauseMonitor.isStrained(battery: false, lowPower: false, thermal: .serious))
        try await show(try solidScene()) { player in
            player.setQuality(RenderQuality(fps: 60).reduced)
            try await Task.sleep(for: .milliseconds(500))
            let image = await player.snapshot()
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(image))
            let corner = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide - 2, y: bitmap.pixelsHigh - 2))
            XCTAssertGreaterThan(corner.redComponent, 0.9)
        }
    }

    /// 透明度带动画、脚本只在 init 里启动动画的图层（常见的「时钟淡入」）必须显示出来。
    /// 原版引擎不运行这种脚本，图层一直停在第一帧的全透明；修正见 scripts/scene-engine-patches。
    func testScriptStartedFadeBecomesVisible() async throws {
        _ = try solidScene("0 0 1")
        try write("models/fade.json", #"{"material":"materials/fade.json","width":640,"height":360}"#)
        try write("materials/fade.json", #"{"passes":[{"shader":"fade","blending":"translucent","cullmode":"nocull","depthtest":"disabled","depthwrite":"disabled"}]}"#)
        try write("shaders/fade.vert", """
        uniform mat4 g_ModelViewProjectionMatrix;
        attribute vec3 a_Position;
        void main() { gl_Position = mul(vec4(a_Position, 1.0), g_ModelViewProjectionMatrix); }
        """)
        try write("shaders/fade.frag", """
        uniform float g_Alpha;
        void main() { gl_FragColor = vec4(1.0, 0.0, 0.0, g_Alpha); }
        """)
        try write("scene.json", #"""
        {"camera":{"center":"0 0 0","eye":"0 0 1","up":"0 1 0"},
         "general":{"clearcolor":"0 0 1","clearenabled":true,"orthogonalprojection":{"width":640,"height":360},
                    "ambientcolor":"0.3 0.3 0.3","skylightcolor":"0.3 0.3 0.3","cameraparallax":false},
         "objects":[{"id":1,"name":"fade","image":"models/fade.json","origin":"320 180 0","scale":"1 1 1","angles":"0 0 0",
                     "size":"640 360","visible":true,
                     "alpha":{"value":1.0,
                              "script":"'use strict';\nexport function init() { thisObject.getAnimation().play(); }",
                              "animation":{"c0":[{"frame":0,"value":0},{"frame":15,"value":1}],
                                           "options":{"fps":60,"length":30,"mode":"single","name":"fade","startpaused":true}}}}],
         "version":1}
        """#)
        try await show(try XCTUnwrap(WorkshopItem.load(from: folder))) { player in
            try await Task.sleep(for: .seconds(2))
            let image = await player.snapshot()
            let color = try XCTUnwrap(NSBitmapImageRep(cgImage: try XCTUnwrap(image)).colorAt(x: 320, y: 180))
            print("fade color:", color)
            XCTAssertGreaterThan(color.redComponent, 0.9)
            XCTAssertLessThan(color.blueComponent, 0.1)
        }
    }

    // MARK: - 自定义选项

    func testPropertiesParseInOrderAndCleanTitles() throws {
        let general = try XCTUnwrap(JSONSerialization.jsonObject(with: Data("""
        {"properties":{
          "b":{"type":"slider","order":2,"min":0,"max":1,"step":0.1,"precision":2,"text":"<b>亮度</b><br/>&amp; 对比","value":0},
          "a":{"type":"bool","order":1,"text":"开关","value":true},
          "c":{"type":"combo","order":3,"text":"模式","value":"2","options":[{"label":"一","value":"1"},{"label":"二","value":"2"}]},
          "schemecolor":{"type":"color","order":0,"text":"ui_browse_properties_scheme_color","value":"0 0 0"},
          "x":{"type":"combo","order":9,"text":"空","options":[]},
          "broken":{"type":"slider","order":8,"min":5,"max":5,"value":5}}}
        """.utf8)) as? [String: Any])
        let list = WorkshopProperty.parse(general)
        XCTAssertEqual(list.map(\.id), ["schemecolor", "a", "b", "c"])
        XCTAssertEqual(list.map(\.title), ["主题颜色", "开关", "亮度 & 对比", "模式"])
        XCTAssertEqual(list[1].defaultValue, .bool(true))
        XCTAssertEqual(list[2].kind, .slider(range: 0...1, step: 0.1, precision: 2))
    }

    func testStoreKeepsOnlyChangedValues() throws {
        let suite = "SceneEngineTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorkshopPropertyStore(defaults: defaults)
        let item = try solidScene()
        let toggle = WorkshopProperty(id: "on", title: "", kind: .toggle, defaultValue: .bool(true))
        let slider = WorkshopProperty(id: "level", title: "", kind: .slider(range: 0...1, step: nil, precision: 2), defaultValue: .number(0))
        store.set(.bool(false), for: toggle, of: item)
        store.set(.number(0.5), for: slider, of: item)
        XCTAssertEqual(WorkshopPropertyStore.overrides(for: item.id, defaults: defaults), #"{"level":0.5,"on":false}"#)
        XCTAssertEqual(store.values(for: item.id), ["on": .bool(false), "level": .number(0.5)])
        store.set(.bool(true), for: toggle, of: item)
        store.set(.number(0), for: slider, of: item)
        XCTAssertNil(WorkshopPropertyStore.overrides(for: item.id, defaults: defaults), "都改回默认值后不再保存")
    }

    func testColorOptionsMatchEngineLayoutAndMarkVideoStale() throws {
        XCTAssertEqual(MemoryLayout<SceneUserOptions>.size, 44)
        XCTAssertEqual(MemoryLayout<SceneUserOptions>.stride, 48)
        XCTAssertEqual(MemoryLayout<SceneUserOptions>.offset(of: \.brightness), 4)
        XCTAssertEqual(MemoryLayout<SceneUserOptions>.offset(of: \.lut), 24)
        XCTAssertEqual(MemoryLayout<SceneUserOptions>.offset(of: \.lutStrength), 32)
        XCTAssertEqual(MemoryLayout<SceneUserOptions>.offset(of: \.flipHorizontal), 36)
        XCTAssertEqual(MemoryLayout<SceneUserOptions>.offset(of: \.playbackRate), 40)

        let suite = "SceneEngineTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WallpaperColorStore(defaults: defaults)
        let item = try solidScene()
        XCTAssertNil(WallpaperAppearance.signature(for: item.id, defaults: defaults))
        var received: [WallpaperColor] = []
        let observer = store.changes.sink { received.append($0.color) }
        defer { observer.cancel() }
        store.set(WallpaperColor(brightness: 40), for: item)
        XCTAssertEqual(store.color(for: item.id).brightness, 40)
        XCTAssertNotNil(WallpaperAppearance.signature(for: item.id, defaults: defaults))
        store.set(.neutral, for: item)
        XCTAssertNil(WallpaperAppearance.signature(for: item.id, defaults: defaults), "恢复默认后和没调过一样")
        XCTAssertEqual(received, [WallpaperColor(brightness: 40), .neutral])
    }

    func testAudioSamplesBecomeInterleavedStereo() {
        var left: [Float] = [1, 2], right: [Float] = [3, 4]
        left.withUnsafeMutableBytes { l in
            right.withUnsafeMutableBytes { r in
                let list = AudioBufferList.allocate(maximumBuffers: 2)
                defer { free(list.unsafeMutablePointer) }
                list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 8, mData: l.baseAddress)
                list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 8, mData: r.baseAddress)
                XCTAssertEqual(SystemAudioSamples.interleavedStereo(list.unsafePointer), [1, 3, 2, 4])
                list.unsafeMutablePointer.pointee.mNumberBuffers = 1
                XCTAssertEqual(SystemAudioSamples.interleavedStereo(list.unsafePointer), [1, 1, 2, 2])
            }
        }
    }
}
