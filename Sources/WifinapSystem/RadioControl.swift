import Foundation
import WifinapCore

/// What the service needs from the radios. Calls block; the service runs them on helper threads.
protocol RadioControl: Sendable {
    func readWiFi() -> RadioReading
    func readBluetooth(timeout: TimeInterval) -> RadioReading
    /// One attempt.
    func setWiFi(_ on: Bool) -> SwitchResult
    func bluetoothAuthorization(timeout: TimeInterval) -> BluetoothAuthorization
    func setBluetooth(_ on: Bool, timeout: TimeInterval) -> SwitchResult
}

struct SystemRadios: RadioControl {
    let bluetooth = Bluetooth()

    func readWiFi() -> RadioReading { WiFi.read() }
    func readBluetooth(timeout: TimeInterval) -> RadioReading { bluetooth.read(timeout: timeout) }
    func bluetoothAuthorization(timeout: TimeInterval) -> BluetoothAuthorization { bluetooth.authorization(timeout: timeout) }
    /// One attempt; the service retries a switch-on itself, with a time limit per attempt.
    func setWiFi(_ on: Bool) -> SwitchResult { WiFi.setOnce(on) }
    func setBluetooth(_ on: Bool, timeout: TimeInterval) -> SwitchResult { bluetooth.set(on, timeout: timeout) }
}

/// Values the service reads from the system at every event.
struct RunEnvironment: Sendable {
    var lid: @Sendable () -> LidState?
    var externalDisplays: @Sendable () -> Int
    var audioAvailable: @Sendable () -> Bool
    var now: @Sendable () -> Date
    /// Monotonic seconds, for the time since `WillSleep`.
    var uptime: @Sendable () -> TimeInterval
    /// Options; read at every event.
    var settings: @Sendable () -> Settings
    /// Powered from the mains; read at every event.
    var onMains: @Sendable () -> Bool = { false }

    static let system = RunEnvironment(
        lid: { Lid.read() },
        externalDisplays: { Displays.externalCount() },
        audioAvailable: { Capabilities.audioAvailable() },
        now: { Date() },
        uptime: { ProcessInfo.processInfo.systemUptime },
        settings: { SettingsStore(defaults: .standard).read() },
        onMains: { PowerSource.onMains() })
}
