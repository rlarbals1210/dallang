import AppKit
import CoreAudio
import Combine

/// Turns every microphone off and on again. macOS has no single switch, so each
/// device is muted, or turned down to zero when it has no mute, and what it
/// really did is read back: the red mark in the notch must not stay if it lies.
@MainActor
final class MicrophoneMute: ObservableObject {
    static let shared = MicrophoneMute()

    /// Changes with the click; taken back when the microphones don't follow.
    @Published private(set) var isMuted = false
    /// Microphones that would not turn off, such as an iPhone's. Never the one in use.
    @Published private(set) var stillOn: [String] = []

    private var timer: Timer?
    /// Answers to an older click are ignored.
    private var turn = 0

    /// A wireless microphone takes up to half a second to answer, so none of
    /// this happens on the main thread. In order: off, then on again.
    fileprivate nonisolated static let queue = DispatchQueue(label: "Dallang.microphones", qos: .userInitiated)

    private init() {}

    func start() {
        Self.queue.async { Microphones.restoreLeftovers() }
    }

    /// On quit, or without its button: nothing would show that they are off.
    func shutdown() {
        guard isMuted else { return }
        changed(to: false)
        Self.queue.sync { Microphones.turnOn() }
    }

    func toggle() {
        let on = !isMuted
        changed(to: on)
        let turn = turn
        Self.queue.async {
            if !on { return Microphones.turnOn() }
            let state = Microphones.turnOff()
            DispatchQueue.main.async { MainActor.assumeIsolated { MicrophoneMute.shared.answered(state, turn) } }
        }
    }

    private func changed(to muted: Bool) {
        turn += 1
        timer?.invalidate()
        timer = nil
        isMuted = muted
        stillOn = []
    }

    private func answered(_ state: Microphones.State, _ turn: Int) {
        guard turn == self.turn else { return }
        guard state.muted else {
            changed(to: false)
            NotchAlertCoordinator.shared.show(
                NotchAlert(style: .symbol("mic.fill"), title: "마이크를 끌 수 없어요",
                           detail: state.stillOn.first.map { clippedForWing($0, limit: 16) }, tint: .orange), duration: 4)
            return
        }
        stillOn = state.stillOn
        let timer = Timer(timeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated { MicrophoneMute.shared.check() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Someone may have turned one back on in System Settings or in a call app.
    private func check() {
        let turn = turn
        Self.queue.async {
            let state = Microphones.state()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let me = MicrophoneMute.shared
                    guard turn == me.turn, me.isMuted else { return }
                    if !state.muted {
                        me.toggle()
                    } else if state.stillOn != me.stillOn {
                        me.stillOn = state.stillOn
                    }
                }
            }
        }
    }
}

/// The devices themselves. Only used on `MicrophoneMute`'s queue.
private enum Microphones {
    struct State {
        let muted: Bool
        let stillOn: [String]
    }

    /// The ones Dallang turned off, with the levels to go back to. Stays until
    /// each one is back on: after a crash, or when a headset was unplugged.
    private static let savedKey = "microphone.savedLevels"
    private static var saved: [String: [String: Double]] {
        get { UserDefaults.standard.dictionary(forKey: savedKey) as? [String: [String: Double]] ?? [:] }
        set { UserDefaults.standard.set(newValue.isEmpty ? nil : newValue, forKey: savedKey) }
    }

    private static var wantsOff = false
    private static var listening = false

    static func restoreLeftovers() {
        guard !saved.isEmpty else { return }
        restore()
        if !saved.isEmpty { listen() }
    }

    static func turnOff() -> State {
        wantsOff = true
        listen()
        silenceAll()
        var result = state()
        if !result.muted {
            // Wireless ones take a moment to answer.
            Thread.sleep(forTimeInterval: 0.4)
            result = state()
        }
        if !result.muted { turnOn() }
        return result
    }

    static func turnOn() {
        wantsOff = false
        restore()
    }

    static func state() -> State {
        let devices = inputs()
        let on = devices.filter { !isSilent($0.id) }
        // The one apps listen to decides, whatever happened to the others.
        let current = defaultInput()
        return State(muted: !devices.isEmpty && on.count < devices.count && !on.contains { $0.id == current },
                     // Virtual microphones have nothing to turn off by themselves.
                     stillOn: on.filter { !$0.isVirtual }.map(\.name))
    }

    private static func silenceAll() {
        var saved = saved
        for device in inputs() where !isSilent(device.id) {
            if setMute(device.id, true), isSilent(device.id) {
                if saved[device.uid] == nil { saved[device.uid] = [:] }
                continue
            }
            var levels: [String: Double] = [:]
            for channel in volumeChannels(device.id) {
                levels[String(channel)] = Double(volume(device.id, channel) ?? 0)
                setVolume(device.id, channel, 0)
            }
            if saved[device.uid]?.isEmpty ?? true { saved[device.uid] = levels }
        }
        self.saved = saved
    }

    private static func restore() {
        var saved = saved
        for device in inputs() {
            guard let levels = saved.removeValue(forKey: device.uid) else { continue }
            setMute(device.id, false)
            for (channel, level) in levels {
                if let channel = UInt32(channel) { setVolume(device.id, channel, Float32(level)) }
            }
        }
        self.saved = saved
    }

    /// A headset connected while everything is off must not be the open one.
    private static func listen() {
        guard !listening else { return }
        listening = true
        var devices = address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &devices, MicrophoneMute.queue) { _, _ in
            if wantsOff { silenceAll() } else if !saved.isEmpty { restore() }
        }
    }

    // MARK: - CoreAudio

    private struct Input {
        let id: AudioObjectID
        let uid: String
        let name: String
        let isVirtual: Bool
    }

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope,
                                _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private static func defaultInput() -> AudioObjectID {
        var property = address(kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal)
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &id)
        return id
    }

    private static func inputs() -> [Input] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var devices = address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &devices, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &devices, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var streams = address(kAudioDevicePropertyStreams, kAudioDevicePropertyScopeInput)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamSize) == noErr, streamSize > 0,
                  let uid = text(id, kAudioDevicePropertyDeviceUID) else { return nil }
            var transport: UInt32 = 0
            var transportAddress = address(kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal)
            var transportSize = UInt32(MemoryLayout<UInt32>.size)
            AudioObjectGetPropertyData(id, &transportAddress, 0, nil, &transportSize, &transport)
            return Input(id: id, uid: uid, name: text(id, kAudioObjectPropertyName) ?? "마이크",
                         isVirtual: transport == kAudioDeviceTransportTypeVirtual || transport == kAudioDeviceTransportTypeAggregate)
        }
    }

    private static func text(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var property = address(selector, kAudioObjectPropertyScopeGlobal)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func isSilent(_ id: AudioObjectID) -> Bool {
        var property = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput)
        if AudioObjectHasProperty(id, &property) {
            var value: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(id, &property, 0, nil, &size, &value) == noErr, value != 0 { return true }
        }
        let levels = volumeChannels(id).compactMap { volume(id, $0) }
        return !levels.isEmpty && levels.allSatisfy { $0 <= 0.005 }
    }

    @discardableResult
    private static func setMute(_ id: AudioObjectID, _ on: Bool) -> Bool {
        var property = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput)
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(id, &property),
              AudioObjectIsPropertySettable(id, &property, &settable) == noErr, settable.boolValue else { return false }
        var value: UInt32 = on ? 1 : 0
        return AudioObjectSetPropertyData(id, &property, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }

    /// The device's one level, or its channels' when it has none.
    private static func volumeChannels(_ id: AudioObjectID) -> [UInt32] {
        func canSet(_ channel: UInt32) -> Bool {
            var property = address(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput, channel)
            var settable: DarwinBoolean = false
            return AudioObjectHasProperty(id, &property)
                && AudioObjectIsPropertySettable(id, &property, &settable) == noErr && settable.boolValue
        }
        if canSet(kAudioObjectPropertyElementMain) { return [kAudioObjectPropertyElementMain] }
        return (1...8).filter(canSet)
    }

    private static func volume(_ id: AudioObjectID, _ channel: UInt32) -> Float32? {
        var property = address(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput, channel)
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func setVolume(_ id: AudioObjectID, _ channel: UInt32, _ level: Float32) {
        var property = address(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput, channel)
        var value = level
        AudioObjectSetPropertyData(id, &property, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
    }
}
