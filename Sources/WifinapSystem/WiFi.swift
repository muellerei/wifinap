import CoreWLAN
import Foundation
import WifinapCore

/// Wi-Fi through the radio itself (CoreWLAN), never through a network service.
public enum WiFi {
    /// Name of the first Wi-Fi interface known to CoreWLAN; `nil` without a Wi-Fi module.
    public static func interfaceName() -> String? {
        CWWiFiClient.shared().interfaceNames()?.sorted().first
    }

    private static func interface() -> CWInterface? {
        guard let name = interfaceName() else { return nil }
        return CWWiFiClient.shared().interface(withName: name)
    }

    /// `on` or `off`; `missing` without a module. `powerOn()` returns a `Bool`, so never `unreadable`.
    public static func read() -> RadioReading {
        guard let interface = interface() else { return .missing }
        return interface.powerOn() ? .on : .off
    }

    /// Whether the system setting asks for an administrator password to switch Wi-Fi (read only).
    /// `false` without a module or a configuration.
    public static func requiresAdministratorForPower() -> Bool {
        interface()?.configuration()?.requireAdministratorForPower ?? false
    }

    /// Switches on or off with the same retry rule as the service: switching on that does not
    /// show "on" gets one more try after `retryDelay`. The service runs the attempts itself, each
    /// under its own time limit; this form is for the probe.
    public static func set(_ on: Bool, retryDelay: TimeInterval = 2) -> SwitchResult {
        var result = setOnce(on)
        guard on, !result.succeeded, result.reading != .missing else { return result }
        Thread.sleep(forTimeInterval: retryDelay)
        result = setOnce(on)
        result.attempts = 2
        return result
    }

    /// One attempt: switches the radio and reads it back. A failing `setPower` (for example a
    /// managed Mac that requires administrator rights) is reported with its error code, never a crash.
    public static func setOnce(_ on: Bool) -> SwitchResult {
        guard let interface = interface() else {
            return SwitchResult(reading: .missing, succeeded: false, error: "no Wi-Fi module", attempts: 0)
        }
        var failure: String?
        do {
            try interface.setPower(on)
        } catch {
            let nsError = error as NSError
            failure = "setPower failed: \(nsError.domain) \(nsError.code)"
        }
        let reading: RadioReading = interface.powerOn() ? .on : .off
        let wanted: RadioReading = on ? .on : .off
        let ok = reading == wanted
        if !ok && failure == nil { failure = "read back \(reading), wanted \(wanted)" }
        return SwitchResult(reading: reading, succeeded: ok, error: ok ? nil : failure, attempts: 1)
    }
}
