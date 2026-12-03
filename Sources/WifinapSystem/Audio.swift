import CoreAudio
import Foundation
import WifinapCore

/// An output device as CoreAudio lists it, with what the probe needs to show.
public struct AudioDeviceInfo: Sendable, Equatable {
    public var uid: String
    /// Four-character transport type, for example `bltn`, `blue`, `virt`.
    public var transport: String
    /// Virtual and aggregate devices (BlackHole, conference software) are left alone.
    public var physical: Bool
    public var hasMute: Bool
    public var hasVolume: Bool
    public var muted: Bool
    public var volume: Double
}

/// Mute and volume of the output devices through CoreAudio. Mute where the device has one,
/// otherwise volume 0 over the virtual main volume (`'vmvc'`, `kAudioHardwareServiceDeviceProperty_VirtualMainVolume`).
public struct CoreAudioOutputs: Sendable {
    public init() {}

    private static let transportVirtual: UInt32 = 0x7669_7274 // 'virt', kAudioDeviceTransportTypeVirtual (AudioHardwareBase.h)
    private static let transportAggregate: UInt32 = 0x6772_7570 // 'grup', kAudioDeviceTransportTypeAggregate (AudioHardwareBase.h)
    private static let transportAutoAggregate: UInt32 = 0x6667_7270 // 'fgrp', kAudioDeviceTransportTypeAutoAggregate (AudioHardwareDeprecated.h)
    private static let virtualMainVolume: UInt32 = 0x766D_7663 // 'vmvc', kAudioHardwareServiceDeviceProperty_VirtualMainVolume (AudioHardwareService.h)

    private static func address(_ selector: UInt32, scope: UInt32 = kAudioObjectPropertyScopeGlobal,
                                element: UInt32 = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private static func get<T: BitwiseCopyable>(_ id: AudioObjectID, _ selector: UInt32, scope: UInt32 = kAudioObjectPropertyScopeGlobal,
                               as value: inout T) -> Bool {
        var address = address(selector, scope: scope)
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr
    }

    private static func settable(_ id: AudioObjectID, _ selector: UInt32) -> Bool {
        var address = address(selector, scope: kAudioDevicePropertyScopeOutput)
        guard AudioObjectHasProperty(id, &address) else { return false }
        var flag: DarwinBoolean = false
        return AudioObjectIsPropertySettable(id, &address, &flag) == noErr && flag.boolValue
    }

    private static func set<T: BitwiseCopyable>(_ id: AudioObjectID, _ selector: UInt32, _ value: T) -> Bool {
        var address = address(selector, scope: kAudioDevicePropertyScopeOutput)
        var copy = value
        return AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<T>.size), &copy) == noErr
    }

    private static func deviceIDs() -> [AudioObjectID] {
        var address = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func hasOutput(_ id: AudioObjectID) -> Bool {
        var address = address(kAudioDevicePropertyStreamConfiguration, scope: kAudioDevicePropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return false }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.contains { $0.mNumberChannels > 0 }
    }

    private static func uid(_ id: AudioObjectID) -> String? {
        var address = address(kAudioDevicePropertyDeviceUID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func fourCC(_ value: UInt32) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((value >> UInt32($0)) & 0xff) }
        let text = String(decoding: bytes, as: UTF8.self)
        return text.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value < 0x7f } ? text : String(format: "0x%08x", value)
    }

    private static func info(_ id: AudioObjectID) -> AudioDeviceInfo? {
        guard hasOutput(id), let uid = uid(id) else { return nil }
        var transport: UInt32 = 0
        _ = get(id, kAudioDevicePropertyTransportType, as: &transport)
        let virtual = [transportVirtual, transportAggregate, transportAutoAggregate].contains(transport)
        let hasMute = settable(id, kAudioDevicePropertyMute)
        let hasVolume = settable(id, virtualMainVolume)
        var mute: UInt32 = 0
        var volume: Float32 = 1
        if hasMute { _ = get(id, kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput, as: &mute) }
        if hasVolume { _ = get(id, virtualMainVolume, scope: kAudioDevicePropertyScopeOutput, as: &volume) }
        return AudioDeviceInfo(uid: uid, transport: fourCC(transport), physical: !virtual, hasMute: hasMute,
                               hasVolume: hasVolume, muted: mute != 0, volume: Double(volume))
    }

    /// All output devices, virtual ones included (for the probe).
    public func allOutputs() -> [AudioDeviceInfo] {
        Self.deviceIDs().compactMap(Self.info)
    }

    /// Physical output devices with their mute and volume.
    public func outputDevices() -> [AudioDevice] {
        allOutputs().filter(\.physical).map { AudioDevice(uid: $0.uid, muted: $0.muted, volume: $0.volume) }
    }

    /// Mutes every physical output device. A device with a mute switch is muted; otherwise
    /// its volume goes to 0. A device that offers neither counts as failed.
    public func muteAll() -> (muted: Int, failed: Int) {
        var muted = 0
        var failed = 0
        for id in Self.deviceIDs() {
            guard let info = Self.info(id), info.physical else { continue }
            let ok: Bool
            if info.hasMute {
                ok = Self.set(id, kAudioDevicePropertyMute, UInt32(1))
            } else if info.hasVolume {
                ok = Self.set(id, Self.virtualMainVolume, Float32(0))
            } else {
                ok = false
            }
            if ok { muted += 1 } else { failed += 1 }
        }
        return (muted, failed)
    }

    /// Puts mute and volume back for the devices that are present; returns their UIDs.
    public func restore(_ entries: [AudioEntry]) -> Set<String> {
        var restored = Set<String>()
        for id in Self.deviceIDs() {
            guard let info = Self.info(id), info.physical, let entry = entries.first(where: { $0.uid == info.uid })
            else { continue }
            var ok = true
            if info.hasVolume { ok = Self.set(id, Self.virtualMainVolume, Float32(entry.volume)) && ok }
            if info.hasMute { ok = Self.set(id, kAudioDevicePropertyMute, UInt32(entry.muted ? 1 : 0)) && ok }
            if ok { restored.insert(info.uid) }
        }
        return restored
    }
}

/// Reports physical output devices that appear in the CoreAudio device list. The handler
/// runs on a private queue; the caller hops to the main actor.
public final class AudioDeviceWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "\(bundleIdentifier).audio-watch")
    private let outputs = CoreAudioOutputs()
    private let handler: @Sendable (String) -> Void
    private var known = Set<String>()

    public init(handler: @escaping @Sendable (String) -> Void) {
        self.handler = handler
    }

    public func start() {
        known = Set(outputs.outputDevices().map(\.uid))
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue) { [weak self] _, _ in
            self?.check()
        }
    }

    private func check() {
        let now = Set(outputs.outputDevices().map(\.uid))
        let added = now.subtracting(known)
        known = now
        for uid in added.sorted() { handler(uid) }
    }
}

/// What `muteAll` did.
struct AudioMuteReport: Sendable, Equatable {
    var muted: Int
    var failed: Int
}

protocol AudioControl: Sendable {
    func outputDevices() -> [AudioDevice]
    func muteAll() -> AudioMuteReport
    func restore(_ entries: [AudioEntry]) -> Set<String>
}

extension CoreAudioOutputs: AudioControl {
    func muteAll() -> AudioMuteReport {
        let result: (muted: Int, failed: Int) = muteAll()
        return AudioMuteReport(muted: result.muted, failed: result.failed)
    }
}
