//
//  SceneEngineLibrary.swift
//  wallhaven
//
//  原生 Metal 场景引擎（WallpaperMachine 的渲染器，GPL-3.0-only）的加载层。
//  引擎是单独的动态库，只在 Apple 芯片 + macOS 15 及以上按需加载；其他系统上不加载，
//  场景继续由 WebGL 渲染器播放。函数签名对应 SceneWallpaperBindings.h。
//

import Foundation

nonisolated final class SceneEngineLibrary: @unchecked Sendable {
    typealias Handle = OpaquePointer
    typealias Signal = @convention(c) (UnsafeMutableRawPointer?) -> Void
    typealias Flag = @convention(c) (UnsafeMutableRawPointer?, Bool) -> Void

    static let fileName = "libScenaSceneEngine.dylib"

    /// 系统不支持、安装包里没有引擎或版本不匹配时为 nil
    static let shared: SceneEngineLibrary? = {
        #if arch(arm64)
        guard #available(macOS 15.0, *), let folder = Bundle.main.privateFrameworksURL else { return nil }
        return SceneEngineLibrary(url: folder.appendingPathComponent(fileName))
        #else
        return nil
        #endif
    }()

    let new: @convention(c) (UnsafeMutablePointer<Handle?>) -> Int32
    let initialize: @convention(c) (Handle) -> Int32
    let shutdown: @convention(c) (Handle) -> Int32
    let delete: @convention(c) (Handle) -> Int32
    let allowHDR: @convention(c) (Handle, Bool) -> Int32
    let initMetal: @convention(c) (Handle, UnsafeMutableRawPointer, UInt32, UInt32, UInt32, UInt32, Double) -> Int32
    let beginReconfigure: @convention(c) (Handle) -> Int32
    let finishReconfigure: @convention(c) (Handle, UnsafeMutableRawPointer, UInt32, UInt32, UInt32, UInt32, Double) -> Int32
    let applyConfig: @convention(c) (Handle, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
                                     UInt32, Bool, Float, Bool, Bool, UnsafePointer<CChar>?) -> Int32
    let setPaused: @convention(c) (Handle, Bool) -> Int32
    /// 参数是 owe_user_options 的地址
    let setUserOptions: @convention(c) (Handle, UnsafeRawPointer) -> Int32
    let setTargetFPS: @convention(c) (Handle, UInt32) -> Int32
    /// 渲染尺寸的倍数（0..1）；画面仍铺满原来的区域
    let setRenderScale: @convention(c) (Handle, Double) -> Int32
    /// 以下两项对整个进程生效
    /// 1：按屏幕上实际显示的大小渲染；0：按作者的画布大小
    let setSceneResolution: @convention(c) (Int32) -> Void
    let setTextureCompression: @convention(c) (Bool) -> Void
    let setVolume: @convention(c) (Handle, Float) -> Int32
    let setMuted: @convention(c) (Handle, Bool) -> Int32
    let setInt: @convention(c) (Handle, UnsafePointer<CChar>, Int32) -> Int32
    let setBool: @convention(c) (Handle, UnsafePointer<CChar>, Bool) -> Int32
    let mouseInput: @convention(c) (Handle, Double, Double) -> Int32
    let mouseEnter: @convention(c) (Handle, Bool) -> Int32
    let mouseButton: @convention(c) (Handle, Int32, Bool) -> Int32
    let onFirstFrame: @convention(c) (Handle, Signal?, UnsafeMutableRawPointer?, Signal?) -> Int32
    let onRenderFailure: @convention(c) (Handle, Signal?, UnsafeMutableRawPointer?, Signal?) -> Int32
    let onAudioRequirement: @convention(c) (Handle, Flag?, UnsafeMutableRawPointer?, Signal?) -> Int32
    /// 采样率、帧数、左右交错的采样；全部场景共用
    let submitAudio: @convention(c) (UInt32, UInt32, UnsafePointer<Float>) -> Int32
    private let backendFailure: @convention(c) (UnsafeMutableRawPointer) -> Int32
    private let failureReason: @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<CChar>?, Int) -> Int
    private let probe: @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>?, UnsafePointer<CChar>?,
                                       UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32
    private let freeString: @convention(c) (UnsafeMutablePointer<CChar>?) -> Void
    private let lastErrorMessage: @convention(c) () -> UnsafePointer<CChar>?
    private let scalingModeName: @convention(c) () -> UnsafePointer<CChar>
    private let audioResponseName: @convention(c) () -> UnsafePointer<CChar>
    private let mediaIntegrationName: @convention(c) () -> UnsafePointer<CChar>

    var scalingMode: UnsafePointer<CChar> { scalingModeName() }
    var audioResponse: UnsafePointer<CChar> { audioResponseName() }
    var mediaIntegration: UnsafePointer<CChar> { mediaIntegrationName() }

    init?(url: URL) {
        guard FileManager.default.fileExists(atPath: url.path),
              let library = dlopen(url.path, RTLD_NOW | RTLD_LOCAL) else { return nil }
        func symbol<T>(_ name: String, as type: T.Type = T.self) -> T? {
            dlsym(library, name).map { unsafeBitCast($0, to: type) }
        }
        // 缺任何一个函数都当作不可用，不会带着半套接口运行
        guard let new: @convention(c) (UnsafeMutablePointer<Handle?>) -> Int32 = symbol("owe_scene_wallpaper_new"),
              let initialize: @convention(c) (Handle) -> Int32 = symbol("owe_scene_wallpaper_init"),
              let shutdown: @convention(c) (Handle) -> Int32 = symbol("owe_scene_wallpaper_shutdown"),
              let delete: @convention(c) (Handle) -> Int32 = symbol("owe_scene_wallpaper_delete"),
              let allowHDR: @convention(c) (Handle, Bool) -> Int32 = symbol("owe_scene_wallpaper_set_display_hdr_output_allowed"),
              let initMetal: @convention(c) (Handle, UnsafeMutableRawPointer, UInt32, UInt32, UInt32, UInt32, Double) -> Int32
                = symbol("owe_scene_wallpaper_init_metal"),
              let beginReconfigure: @convention(c) (Handle) -> Int32 = symbol("owe_scene_wallpaper_begin_surface_reconfigure"),
              let finishReconfigure: @convention(c) (Handle, UnsafeMutableRawPointer, UInt32, UInt32, UInt32, UInt32, Double) -> Int32
                = symbol("owe_scene_wallpaper_finish_surface_reconfigure"),
              let applyConfig: @convention(c) (Handle, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
                                               UInt32, Bool, Float, Bool, Bool, UnsafePointer<CChar>?) -> Int32
                = symbol("owe_scene_wallpaper_apply_config"),
              let setPaused: @convention(c) (Handle, Bool) -> Int32 = symbol("owe_scene_wallpaper_set_paused"),
              let setUserOptions: @convention(c) (Handle, UnsafeRawPointer) -> Int32 = symbol("owe_scene_wallpaper_set_user_options"),
              let setTargetFPS: @convention(c) (Handle, UInt32) -> Int32 = symbol("owe_scene_wallpaper_set_target_fps"),
              let setRenderScale: @convention(c) (Handle, Double) -> Int32 = symbol("owe_scene_wallpaper_set_render_scale"),
              let setSceneResolution: @convention(c) (Int32) -> Void = symbol("owe_set_scene_resolution"),
              let setTextureCompression: @convention(c) (Bool) -> Void = symbol("owe_set_scene_texture_compression_enabled"),
              let setVolume: @convention(c) (Handle, Float) -> Int32 = symbol("owe_scene_wallpaper_set_audio_volume"),
              let setMuted: @convention(c) (Handle, Bool) -> Int32 = symbol("owe_scene_wallpaper_set_audio_muted"),
              let setInt: @convention(c) (Handle, UnsafePointer<CChar>, Int32) -> Int32 = symbol("owe_scene_wallpaper_set_property_int32"),
              let setBool: @convention(c) (Handle, UnsafePointer<CChar>, Bool) -> Int32 = symbol("owe_scene_wallpaper_set_property_bool"),
              let mouseInput: @convention(c) (Handle, Double, Double) -> Int32 = symbol("owe_scene_wallpaper_mouse_input"),
              let mouseEnter: @convention(c) (Handle, Bool) -> Int32 = symbol("owe_scene_wallpaper_mouse_enter"),
              let mouseButton: @convention(c) (Handle, Int32, Bool) -> Int32 = symbol("owe_scene_wallpaper_mouse_button"),
              let onFirstFrame: @convention(c) (Handle, Signal?, UnsafeMutableRawPointer?, Signal?) -> Int32
                = symbol("owe_scene_wallpaper_set_first_frame_callback"),
              let onRenderFailure: @convention(c) (Handle, Signal?, UnsafeMutableRawPointer?, Signal?) -> Int32
                = symbol("owe_scene_wallpaper_set_render_failure_callback"),
              let onAudioRequirement: @convention(c) (Handle, Flag?, UnsafeMutableRawPointer?, Signal?) -> Int32
                = symbol("owe_scene_wallpaper_set_audio_requirement_callback"),
              let submitAudio: @convention(c) (UInt32, UInt32, UnsafePointer<Float>) -> Int32 = symbol("owe_audio_submit_frames"),
              let backendFailure: @convention(c) (UnsafeMutableRawPointer) -> Int32 = symbol("owe_scene_wallpaper_backend_failure"),
              let failureReason: @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<CChar>?, Int) -> Int
                = symbol("owe_scene_wallpaper_backend_failure_reason"),
              let probe: @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>?, UnsafePointer<CChar>?,
                                         UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32
                = symbol("owe_scene_capability_probe"),
              let freeString: @convention(c) (UnsafeMutablePointer<CChar>?) -> Void = symbol("owe_free_string"),
              let lastErrorMessage: @convention(c) () -> UnsafePointer<CChar>? = symbol("owe_last_error"),
              let scalingModeName: @convention(c) () -> UnsafePointer<CChar> = symbol("owe_property_scaling_mode"),
              let audioResponseName: @convention(c) () -> UnsafePointer<CChar> = symbol("owe_property_audio_response_enabled"),
              let mediaIntegrationName: @convention(c) () -> UnsafePointer<CChar> = symbol("owe_property_media_integration_enabled")
        else {
            dlclose(library)
            return nil
        }
        self.new = new
        self.initialize = initialize
        self.shutdown = shutdown
        self.delete = delete
        self.allowHDR = allowHDR
        self.initMetal = initMetal
        self.beginReconfigure = beginReconfigure
        self.finishReconfigure = finishReconfigure
        self.applyConfig = applyConfig
        self.setPaused = setPaused
        self.setUserOptions = setUserOptions
        self.setTargetFPS = setTargetFPS
        self.setRenderScale = setRenderScale
        self.setSceneResolution = setSceneResolution
        self.setTextureCompression = setTextureCompression
        self.setVolume = setVolume
        self.setMuted = setMuted
        self.setInt = setInt
        self.setBool = setBool
        self.mouseInput = mouseInput
        self.mouseEnter = mouseEnter
        self.mouseButton = mouseButton
        self.onFirstFrame = onFirstFrame
        self.onRenderFailure = onRenderFailure
        self.onAudioRequirement = onAudioRequirement
        self.submitAudio = submitAudio
        self.backendFailure = backendFailure
        self.failureReason = failureReason
        self.probe = probe
        self.freeString = freeString
        self.lastErrorMessage = lastErrorMessage
        self.scalingModeName = scalingModeName
        self.audioResponseName = audioResponseName
        self.mediaIntegrationName = mediaIntegrationName
    }

    var lastError: String { lastErrorMessage().map { String(cString: $0) } ?? "未知错误" }

    /// 引擎画不了这个场景的原因；能画时为 nil
    func failure(of handle: Handle) -> String? {
        let scene = UnsafeMutableRawPointer(handle)
        guard backendFailure(scene) != 0 else { return nil }
        let length = failureReason(scene, nil, 0)
        guard length > 0 else { return "不支持的场景" }
        var buffer = [CChar](repeating: 0, count: length + 1)
        _ = failureReason(scene, &buffer, buffer.count)
        return String(cString: buffer)
    }

    /// 不显示画面，只检查场景能不能加载；能加载时为 nil。要解析整个场景，不要在主线程调用
    func loadProblem(project: URL, assets: URL) -> String? {
        var output: UnsafeMutablePointer<CChar>?
        guard probe(project.path, assets.path, nil, nil, &output) == 0, let output else { return lastError }
        defer { freeString(output) }
        guard let report = try? JSONSerialization.jsonObject(with: Data(String(cString: output).utf8)) as? [String: Any] else { return nil }
        if let error = report["read_error"] as? String, !error.isEmpty { return error }
        guard let stage = report["failure_stage"] as? String, !stage.isEmpty else { return nil }
        return (report["failure_reason"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? stage
    }
}
