//
//  SystemAudioTap.swift
//  wallhaven
//
//  把系统正在播放的声音交给场景引擎，供随音乐变化的壁纸使用。
//  只在开关打开、且正在播放的场景确实用到声音时采集；声音只在内存里分析，不录制也不保存。
//

import AudioToolbox
import CoreAudio
import Foundation

final class SystemAudioTap {
    static let shared = SystemAudioTap()
    static let enabledKey = "sceneEngine.audioResponse"

    private var clients: Set<ObjectIdentifier> = []
    private var session: AnyObject?

    /// 场景开始或不再需要声音
    func setNeeded(_ needed: Bool, by client: AnyObject, library: SceneEngineLibrary) {
        if needed { clients.insert(ObjectIdentifier(client)) } else { clients.remove(ObjectIdentifier(client)) }
        guard #available(macOS 15.0, *) else { return }
        if clients.isEmpty {
            (session as? TapSession)?.stop()
            session = nil
        } else if session == nil {
            do {
                session = try TapSession(library: library)
            } catch {
                NSLog("Scena 系统声音采集未启动：%@", error.localizedDescription)
            }
        }
    }
}

@available(macOS 15.0, *)
nonisolated private final class TapSession {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "com.roayc.wallhaven.system-audio", qos: .userInteractive)

    init(library: SceneEngineLibrary) throws {
        do {
            // 不采集 Scena 自己的声音，否则壁纸的背景音乐会驱动壁纸自己
            let description = CATapDescription(stereoGlobalTapButExcludeProcesses: Self.ownProcess().map { [$0] } ?? [])
            description.name = "Scena"
            description.isPrivate = true
            description.muteBehavior = .unmuted
            try Self.check(AudioHardwareCreateProcessTap(description, &tap))

            var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            var format = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            try Self.check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format))
            guard format.mSampleRate >= 1, format.mBitsPerChannel == 32,
                  format.mFormatFlags & kAudioFormatFlagIsFloat != 0 else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioFormatUnsupportedDataFormatError)) }

            try Self.check(AudioHardwareCreateAggregateDevice([
                kAudioAggregateDeviceNameKey: "Scena",
                kAudioAggregateDeviceUIDKey: "scena-system-audio-\(UUID().uuidString)",
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceTapAutoStartKey: false,
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey: true
                ]]
            ] as CFDictionary, &device))

            let rate = UInt32(format.mSampleRate)
            let submit = library.submitAudio
            try Self.check(AudioDeviceCreateIOProcIDWithBlock(&ioProc, device, queue) { _, input, _, _, _ in
                guard let stereo = Self.interleavedStereo(input) else { return }
                stereo.withUnsafeBufferPointer { if let base = $0.baseAddress { _ = submit(rate, UInt32($0.count / 2), base) } }
            })
            try Self.check(AudioDeviceStart(device, ioProc))
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if device != kAudioObjectUnknown {
            if let ioProc {
                AudioDeviceStop(device, ioProc)
                AudioDeviceDestroyIOProcID(device, ioProc)
            }
            AudioHardwareDestroyAggregateDevice(device)
        }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        ioProc = nil
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    static func interleavedStereo(_ list: UnsafePointer<AudioBufferList>) -> [Float]? {
        SystemAudioSamples.interleavedStereo(list)
    }

    private static func ownProcess() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var pid = getpid()
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                                UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }

    private static func check(_ status: OSStatus) throws {
        if status != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}

nonisolated enum SystemAudioSamples {
    /// 整理成左右交错的双声道；单声道复制到两边，左右分开的两个缓冲合并
    static func interleavedStereo(_ list: UnsafePointer<AudioBufferList>) -> [Float]? {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard let first = buffers.first, let data = first.mData, first.mNumberChannels > 0 else { return nil }
        let channels = Int(first.mNumberChannels)
        let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size / channels
        guard frames > 0 else { return nil }
        let left = data.assumingMemoryBound(to: Float.self)
        var right = left + (channels > 1 ? 1 : 0)
        if channels == 1, buffers.count > 1, let second = buffers[1].mData, buffers[1].mDataByteSize == first.mDataByteSize {
            right = second.assumingMemoryBound(to: Float.self)
        }
        return [Float](unsafeUninitializedCapacity: frames * 2) { output, count in
            for frame in 0..<frames {
                output[frame * 2] = left[frame * channels]
                output[frame * 2 + 1] = right[frame * channels]
            }
            count = frames * 2
        }
    }
}
