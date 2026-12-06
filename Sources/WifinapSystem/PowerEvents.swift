import Foundation
import IOKit
import IOKit.pwr_mgt
import WifinapCore

// Message codes. Swift does not import these macros, so they are literals.
/// `kIOMessageCanSystemSleep` (IOMessage.h)
private let messageCanSystemSleep: UInt32 = 0xe000_0270
/// `kIOMessageSystemWillSleep` (IOMessage.h)
private let messageWillSleep: UInt32 = 0xe000_0280
/// `kIOMessageSystemWillPowerOn` (IOMessage.h)
private let messageWillPowerOn: UInt32 = 0xe000_0320
/// `kIOMessageSystemHasPoweredOn` (IOMessage.h)
private let messageHasPoweredOn: UInt32 = 0xe000_0300
/// `kIOPMMessageClamshellStateChange` (IOPM.h)
private let messageClamshellStateChange: UInt32 = 0xe003_4100
/// `kClamshellStateBit`, lid closed (IOPM.h)
private let clamshellStateBit: UInt = 1 << 0
/// `kClamshellSleepBit`, closing the lid causes sleep (IOPM.h)
private let clamshellSleepBit: UInt = 1 << 1

/// Delay before a "lid closed" message is passed on. macOS sends one more "closed"
/// 150 to 160 ms before "opened" when the lid goes up (measured).
let lidDebounce: TimeInterval = 0.3

/// A message as macOS sent it: before debouncing and before any acknowledgement. The sleep
/// record watches these; `Event` stays what drives switching.
public enum RawPowerMessage: Equatable, Sendable {
    case canSystemSleep
    case willSleep
    case willPowerOn
    case hasPoweredOn
    case clamshell(closed: Bool)
}

/// Power and lid messages from macOS, as `WifinapCore.Event`, on the main actor.
/// Must be created and used on the main thread with the main run loop running.
@MainActor
public final class PowerEvents {
    public private(set) var awake = true
    private let handler: @MainActor (Event) -> Void
    private let onRaw: @MainActor (RawPowerMessage) -> Void
    private var rootPort: io_connect_t = 0
    private var powerNotifier: io_object_t = 0
    private var lidNotifier: io_object_t = 0
    private var notificationPort: IONotificationPortRef?
    private var pendingSleepID: Int?
    private var pendingLidClosed: DispatchWorkItem?

    /// `handler` receives every event on the main actor. For `.willSleep` it must call
    /// `acknowledgeWillSleep()` in time; `.canSystemSleep` is acknowledged here at once.
    /// `onRaw` gets every power and clamshell message first, before `handler` and before any
    /// acknowledgement, without debouncing.
    public init(handler: @escaping @MainActor (Event) -> Void,
                onRaw: @escaping @MainActor (RawPowerMessage) -> Void = { _ in }) {
        self.handler = handler
        self.onRaw = onRaw
    }

    nonisolated static func rawMessage(power type: UInt32) -> RawPowerMessage? {
        switch type {
        case messageCanSystemSleep: .canSystemSleep
        case messageWillSleep: .willSleep
        case messageWillPowerOn: .willPowerOn
        case messageHasPoweredOn: .hasPoweredOn
        default: nil
        }
    }

    nonisolated static func rawMessage(clamshellType type: UInt32, bits: UInt) -> RawPowerMessage? {
        type == messageClamshellStateChange ? .clamshell(closed: bits & clamshellStateBit != 0) : nil
    }

    public func start() throws {
        let refcon = Unmanaged.passUnretained(self).toOpaque()

        var port: IONotificationPortRef?
        rootPort = IORegisterForSystemPower(refcon, &port, powerCallback, &powerNotifier)
        guard rootPort != 0, let port else { throw PowerEventsError.registrationFailed("IORegisterForSystemPower") }
        notificationPort = port
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(),
                           .commonModes)

        let service = RootDomain.service()
        guard service != 0 else { throw PowerEventsError.registrationFailed("IOPMrootDomain") }
        defer { IOObjectRelease(service) }
        let result = IOServiceAddInterestNotification(port, service, kIOGeneralInterest, lidCallback, refcon,
                                                      &lidNotifier)
        guard result == KERN_SUCCESS else { throw PowerEventsError.registrationFailed("lid interest notification") }
    }

    /// Confirms a pending `WillSleep`. Does nothing when none is pending.
    public func acknowledgeWillSleep() {
        guard let id = pendingSleepID else { return }
        pendingSleepID = nil
        IOAllowPowerChange(rootPort, id)
    }

    fileprivate func handlePower(type: UInt32, argument: UInt) {
        let id = Int(bitPattern: argument)
        if let raw = Self.rawMessage(power: type) { onRaw(raw) }
        switch type {
        case messageCanSystemSleep:
            IOAllowPowerChange(rootPort, id)
            handler(.canSystemSleep)
        case messageWillSleep:
            awake = false
            pendingSleepID = id
            // WillSleep decides; a held-back "lid closed" no longer counts.
            pendingLidClosed?.cancel()
            pendingLidClosed = nil
            handler(.willSleep)
        case messageHasPoweredOn:
            awake = true
            handler(.hasPoweredOn)
        default:
            break // WillPowerOn and others need no action and no acknowledgement
        }
    }

    fileprivate func handleLid(type: UInt32, argument: UInt) {
        guard type == messageClamshellStateChange else { return }
        let bits = argument
        if let raw = Self.rawMessage(clamshellType: type, bits: bits) { onRaw(raw) }
        if bits & clamshellStateBit != 0 {
            let causesSleep = bits & clamshellSleepBit != 0
            pendingLidClosed?.cancel()
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.pendingLidClosed = nil
                    self.handler(.lidClosed(causesSleep: causesSleep))
                }
            }
            pendingLidClosed = work
            DispatchQueue.main.asyncAfter(deadline: .now() + lidDebounce, execute: work)
        } else {
            // Opened inside the debounce window: the held-back "closed" is dropped.
            pendingLidClosed?.cancel()
            pendingLidClosed = nil
            handler(.lidOpened)
        }
    }
}

public enum PowerEventsError: Error {
    case registrationFailed(String)
}

private func powerCallback(refcon: UnsafeMutableRawPointer?, service: io_service_t, type: UInt32,
                           argument: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    let events = Unmanaged<PowerEvents>.fromOpaque(refcon)
    let value = UInt(bitPattern: argument)
    MainActor.assumeIsolated { events.takeUnretainedValue().handlePower(type: type, argument: value) }
}

private func lidCallback(refcon: UnsafeMutableRawPointer?, service: io_service_t, type: UInt32,
                         argument: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    let events = Unmanaged<PowerEvents>.fromOpaque(refcon)
    let value = UInt(bitPattern: argument)
    MainActor.assumeIsolated { events.takeUnretainedValue().handleLid(type: type, argument: value) }
}
