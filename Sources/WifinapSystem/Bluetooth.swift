import CoreBluetooth
import Foundation
import WifinapCore

/// Bluetooth through the private `IOBluetoothPreference{Get,Set}ControllerPowerState`
/// functions, loaded with `dlsym` (exported by IOBluetooth, no header). All calls run on
/// one serial queue with a time limit: a hanging call finishes there, and a later "on"
/// runs after it, so the end state is right.
public final class Bluetooth: Sendable {
    public static let defaultTimeout: TimeInterval = 2
    public static let defaultGetSymbol = "IOBluetoothPreferenceGetControllerPowerState"
    public static let defaultSetSymbol = "IOBluetoothPreferenceSetControllerPowerState"

    typealias GetFunction = @Sendable () -> Int32
    typealias SetFunction = @Sendable (Int32) -> Void
    /// The C signatures as `dlsym` finds them. They are wrapped into the closures above, so tests
    /// can hand in their own functions through `init(get:set:)`.
    private typealias CGetFunction = @convention(c) () -> Int32
    private typealias CSetFunction = @convention(c) (Int32) -> Void
    /// Interval between read-backs while waiting for a switch to take effect.
    static let pollInterval: TimeInterval = 0.05

    private let getFunction: GetFunction?
    private let setFunction: SetFunction?
    private let authorizationSource: @Sendable () -> BluetoothAuthorization
    private let queue = DispatchQueue(label: "\(bundleIdentifier).bluetooth")

    /// A missing symbol leaves the adapter reporting `missing`; the rest keeps working.
    public init(getSymbol: String = Bluetooth.defaultGetSymbol, setSymbol: String = Bluetooth.defaultSetSymbol) {
        let handle = dlopen(Bluetooth.frameworkPath, RTLD_LAZY)
        func load<T>(_ name: String, as type: T.Type) -> T? {
            guard let handle, let symbol = dlsym(handle, name) else { return nil }
            return unsafeBitCast(symbol, to: type)
        }
        getFunction = load(getSymbol, as: CGetFunction.self).map { cGet -> GetFunction in { cGet() } }
        setFunction = load(setSymbol, as: CSetFunction.self).map { cSet -> SetFunction in { cSet($0) } }
        authorizationSource = Bluetooth.systemAuthorization
    }

    /// Takes the controller functions directly; for tests.
    init(get: GetFunction?, set: SetFunction?,
         authorization: @escaping @Sendable () -> BluetoothAuthorization = { .allowedAlways }) {
        getFunction = get
        setFunction = set
        authorizationSource = authorization
    }

    /// The grant as the system reports it; a class property, so it creates no manager and opens no
    /// window. `.unknown` when the read does not finish within `timeout`.
    public func authorization(timeout: TimeInterval = Bluetooth.defaultTimeout) -> BluetoothAuthorization {
        let source = authorizationSource
        return run(timeout: timeout, { source() }) ?? .unknown
    }

    /// Reads the real property; replaced in tests.
    private static func systemAuthorization() -> BluetoothAuthorization {
        switch CBManager.authorization {
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        case .allowedAlways: .allowedAlways
        @unknown default: .unknown
        }
    }

    public var available: Bool { getFunction != nil && setFunction != nil }

    /// Runs `body` on the Bluetooth queue; `nil` when it does not finish within `timeout`.
    private func run<T: Sendable>(timeout: TimeInterval, _ body: @escaping @Sendable () -> T) -> T? {
        let box = Box<T>()
        let done = DispatchSemaphore(value: 0)
        queue.async {
            box.set(body())
            done.signal()
        }
        guard done.wait(timeout: .now() + timeout) == .success else { return nil }
        return box.value
    }

    private static func reading(_ raw: Int32) -> RadioReading {
        switch raw {
        case 0: .off
        case 1: .on
        default: .missing // anything else: the function does not behave as known
        }
    }

    /// `unreadable` when the call does not return within `timeout`.
    public func read(timeout: TimeInterval = Bluetooth.defaultTimeout) -> RadioReading {
        readWithReason(timeout: timeout).reading
    }

    /// Like `read`, and says why the result is `missing`: no function to call, or an answer
    /// other than 0 or 1.
    public func readWithReason(timeout: TimeInterval = Bluetooth.defaultTimeout)
        -> (reading: RadioReading, reason: BluetoothMissingReason?) {
        guard let getFunction else { return (.missing, .functionNotFound) }
        guard let raw = run(timeout: timeout, { getFunction() }) else { return (.unreadable, nil) }
        let reading = Bluetooth.reading(raw)
        return (reading, reading == .missing ? .unexpectedAnswer : nil)
    }

    private static let frameworkPath = "/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth"

    /// Whether both control functions can be found. Only looks the symbols up and calls nothing.
    public static func check(getSymbol: String = defaultGetSymbol,
                             setSymbol: String = defaultSetSymbol) -> (get: Bool, set: Bool) {
        guard let handle = dlopen(frameworkPath, RTLD_LAZY) else { return (false, false) }
        return (dlsym(handle, getSymbol) != nil, dlsym(handle, setSymbol) != nil)
    }

    /// The line `wifinap-probe bluetooth check` prints, and its exit code.
    public static func checkLine(get: Bool, set: Bool) -> (text: String, exitCode: Int32) {
        ("bluetooth check: get=\(get ? "found" : "missing") set=\(set ? "found" : "missing")",
         get && set ? 0 : 1)
    }

    /// Switches, then reads the state every `pollInterval` until it matches or `timeout` ends the
    /// attempt: the controller applies the change asynchronously, so an immediate read-back still
    /// shows the old state. Switching on that does not show "on" gets one more try after
    /// `retryDelay` (a cold start of Bluetooth takes about 3 s); the time limit applies per attempt.
    public func set(_ on: Bool, timeout: TimeInterval = Bluetooth.defaultTimeout,
                    retryDelay: TimeInterval = 2) -> SwitchResult {
        guard let getFunction, let setFunction else {
            return SwitchResult(reading: .missing, succeeded: false, error: "Bluetooth control function missing", attempts: 0)
        }
        let wanted: RadioReading = on ? .on : .off
        let value: Int32 = on ? 1 : 0
        var reading = RadioReading.unreadable
        var attempts = 0
        var timedOut = false
        repeat {
            if attempts > 0 { Thread.sleep(forTimeInterval: retryDelay) }
            attempts += 1
            func take(_ raw: Int32?) {
                timedOut = raw == nil
                reading = raw.map(Bluetooth.reading) ?? .unreadable
            }
            let deadline = Date().addingTimeInterval(timeout)
            take(run(timeout: timeout) { () -> Int32 in
                setFunction(value)
                return getFunction()
            })
            while !timedOut, reading != wanted {
                let remaining = deadline.timeIntervalSinceNow
                if remaining <= 0 { break }
                Thread.sleep(forTimeInterval: min(Bluetooth.pollInterval, remaining))
                let left = deadline.timeIntervalSinceNow
                if left <= 0 { break }
                take(run(timeout: left) { getFunction() })
            }
        } while on && reading != wanted && attempts < 2
        let ok = reading == wanted
        let error: String?
        if ok {
            error = nil
        } else if timedOut {
            error = "timed out after \(timeout) s"
        } else {
            error = "read back \(reading), wanted \(wanted)"
        }
        return SwitchResult(reading: reading, succeeded: ok, error: error, attempts: attempts)
    }
}

private final class Box<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T?
    func set(_ value: T) { lock.lock(); stored = value; lock.unlock() }
    var value: T? { lock.lock(); defer { lock.unlock() }; return stored }
}
