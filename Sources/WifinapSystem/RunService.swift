import Foundation
import WifinapCore

/// The service state behind `wifinap run`: takes events, asks `decide`, and carries out the
/// actions one after another. Lives on the main actor; every blocking call (radios, files) runs
/// on a helper thread with a time limit, so the main thread and its run loop never wait.
@MainActor
final class RunService {
    private struct Work {
        /// `nil` is a hand-switch check (see `takeOverCheck`): no power event, same queue.
        var event: Event?
        /// `awake` as it was when the event arrived.
        var awake: Bool
        var warmUp = false
    }

    private let radios: RadioControl
    private let audio: AudioControl
    private let store: StateStore
    private let env: RunEnvironment
    private let log: RunLogger
    private let sleepDeadline: TimeInterval
    private let wifiRetryDelay: TimeInterval
    private let takeOverFirstDelay: TimeInterval
    private let takeOverInterval: TimeInterval
    private let wakeSource: any WakeReadingSource
    private let sleepStore: any SleepStore
    /// The sleep record. Fed by raw power messages, read and updated on the main actor only.
    private var tracker = SleepTracker()
    /// File writes of the sleep record, one after another, off the main actor. Nobody waits for them.
    private let sleepQueue = DispatchQueue(label: "net.muellerei.wifinap.sleep-record")
    private let sleepWriteErrors = OncePerPhase()

    /// Confirms a pending `WillSleep` (set by the code that owns `PowerEvents`).
    var acknowledgeWillSleep: @MainActor () -> Void = {}

    /// The leading copy of the saved state; the file follows it.
    private(set) var saved: SavedState?
    private var awake = true
    private var willSleepAt: TimeInterval?
    private var pending: [Work] = []
    private var worker: Task<Void, Never>?
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []
    private var acknowledgeTimer: DispatchWorkItem?
    private var executingRestore = false
    private var abortRestore = false
    private var forceOffAfterAbort = false
    private var takeOverTimer: Task<Void, Never>?
    /// Radios seen off since the last close; reset when a close saves.
    private var seenOff = SeenOff()

    init(radios: RadioControl, audio: AudioControl, store: StateStore, environment: RunEnvironment, log: RunLogger,
         sleepDeadline: TimeInterval = TimeBudget.sleepDeadline, wifiRetryDelay: TimeInterval = 2,
         takeOverFirstDelay: TimeInterval = 10, takeOverInterval: TimeInterval = 10,
         wakeSource: any WakeReadingSource = WakeReader(), sleepStore: (any SleepStore)? = nil) {
        self.wakeSource = wakeSource
        self.sleepStore = sleepStore ?? FileSleepStore(directory: store.directory)
        self.wifiRetryDelay = wifiRetryDelay
        self.takeOverFirstDelay = takeOverFirstDelay
        self.takeOverInterval = takeOverInterval
        self.radios = radios
        self.audio = audio
        self.store = store
        self.env = environment
        self.log = log
        self.sleepDeadline = sleepDeadline
        do {
            saved = try store.read()
        } catch {
            // Treated as no saved state; the file stays until the next lid close overwrites it.
            log.error("saved state unusable (\(error)), treated as none")
        }
    }

    /// Loads the sleep record from its file. Called by `wifinap run` at start, not by the
    /// initializer: `uninstall` builds a service too and must only delete the file. An unusable
    /// file starts the record empty; the next phase writes a new file. An open phase is checked
    /// first: it is dropped when it cannot be trusted, else continued with a gap, and the file
    /// is written once either way.
    func loadSleepRecord() {
        let file: SleepFile?
        do {
            file = try sleepStore.read()
        } catch {
            log.error("sleep record unusable (\(error)), starting empty")
            return
        }
        guard let file else { return }
        guard var phase = file.current else {
            tracker = SleepTracker(current: nil, last: file.last)
            return
        }
        let boot = wakeSource.bootTime()
        let lid = env.lid()?.closed
        // The reading only matters for a closed lid.
        let reading = lid == true ? wakeSource.read() : nil
        switch SleepResume.decide(phase: phase, bootTime: boot, lidClosed: lid, reading: reading) {
        case .drop(let reason):
            tracker = SleepTracker(current: nil, last: file.last)
            log.notice("sleep record dropped: \(reason)")
        case .resume:
            phase.gap = true
            tracker = SleepTracker(current: phase, last: file.last)
        }
        writeSleepFile()
    }

    private func writeSleepFile() {
        let file = SleepFile(current: tracker.current, last: tracker.last)
        let store = sleepStore, log = self.log, errors = sleepWriteErrors
        sleepQueue.async {
            do {
                try store.write(file)
            } catch {
                if errors.first() { log.error("sleep record write failed: \(error); continuing without it") }
            }
        }
    }

    /// Entry point for every raw power and clamshell message, before debouncing. Runs beside the
    /// switching: it reads three values and hands the file write to its own queue.
    func handleRaw(_ message: RawPowerMessage) {
        let event: TrackerEvent = switch message {
        case .canSystemSleep: .canSystemSleep
        case .willSleep: .willSleep
        case .willPowerOn: .willPowerOn
        case .hasPoweredOn: .hasPoweredOn
        case .clamshell(let closed): .clamshell(closed: closed)
        }
        feedTracker(event)
    }

    /// Returns when every sleep record write handed out so far has finished.
    func waitForSleepWrites() async {
        await withCheckedContinuation { continuation in sleepQueue.async { continuation.resume() } }
    }

    private func feedTracker(_ event: TrackerEvent) {
        let wasOpen = tracker.current != nil
        // Without a phase nothing is read; only `WillSleep` starts one.
        let output = tracker.handle(event, reading: wasOpen ? wakeSource.read() : nil,
                                    lidClosed: wasOpen ? env.lid()?.closed : nil, now: env.now())
        if !wasOpen, tracker.current != nil { sleepWriteErrors.reset() }  // a new phase
        for line in output.lines {
            switch line.level {
            case .notice: log.notice(line.text)
            case .error: log.error(line.text)
            }
        }
        guard output.needsWrite else { return }
        writeSleepFile()
    }

    /// Warms up Bluetooth, then decides for `.started`.
    func start() {
        pending.append(Work(event: .started, awake: true, warmUp: true))
        drain()
    }

    /// Uninstall: warms up Bluetooth, then decides for `.uninstall` on the same queue.
    func startUninstall() {
        pending.append(Work(event: .uninstall, awake: true, warmUp: true))
        drain()
    }

    /// Entry point for every event from `PowerEvents`.
    func handle(_ event: Event) {
        switch event {
        case .canSystemSleep:
            return // already acknowledged by `PowerEvents`; `decide` has nothing to do
        case .willSleep:
            awake = false
            stopTakeOverTimer()
            willSleepAt = env.uptime()
            startAcknowledgeTimer()
            if executingRestore { abortRestore = true }
        case .hasPoweredOn:
            awake = true
        case .lidOpened:
            feedTracker(.lidOpened)
        default:
            break
        }
        pending.append(Work(event: event, awake: awake))
        drain()
    }

    /// Returns when no event is waiting or running.
    func waitUntilIdle() async {
        guard worker != nil else { return }
        await withCheckedContinuation { idleWaiters.append($0) }
    }

    // MARK: - Event queue

    private func drain() {
        guard worker == nil else { return }
        worker = Task { @MainActor [self] in
            while !pending.isEmpty {
                await process(pending.removeFirst())
                updateTakeOverTimer()
            }
            worker = nil
            // The queue is empty: let the system sleep now instead of at the deadline.
            confirmWillSleep()
            let waiters = idleWaiters
            idleWaiters = []
            for waiter in waiters { waiter.resume() }
        }
    }

    private func startAcknowledgeTimer() {
        acknowledgeTimer?.cancel()
        let timer = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.confirmWillSleep() }
        }
        acknowledgeTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + sleepDeadline, execute: timer)
    }

    private func confirmWillSleep() {
        // The short budget only holds while the confirmation is pending; a dark wake has no `HasPoweredOn`.
        willSleepAt = nil
        acknowledgeTimer?.cancel()
        acknowledgeTimer = nil
        acknowledgeWillSleep()
    }

    private func sinceWillSleep() -> TimeInterval? {
        willSleepAt.map { env.uptime() - $0 }
    }

    // MARK: - One event

    private func process(_ work: Work) async {
        guard let event = work.event else {
            await takeOverCheck()
            return
        }
        if work.warmUp {
            let reading = await offload { [radios] in radios.readBluetooth(timeout: TimeBudget.adapterLimit) }
            log.notice("bluetooth warm-up read: \(reading)")
            let grant = await offload { [radios] in radios.bluetoothAuthorization(timeout: TimeBudget.adapterLimit) }
            log.notice("bluetooth authorization: \(grant.word)")
        }
        let lid = env.lid()
        let lidClosed = lid?.closed ?? false
        let audioAvailable = env.audioAvailable()
        let settings = env.settings()

        var actions: [Action]
        var mutedAgain = false
        let forceOff = forceOffAfterAbort && saved?.active == true
        if case .willSleep = event { forceOffAfterAbort = false }
        if case .willSleep = event, forceOff {
            // A restore was cut short by this sleep before `finishRadios`: switch off again, without
            // a new `save`. The saved state is still active, so `decide` would return nothing.
            // (After `finishRadios` it is inactive, and `decide` closes with a full `save`.)
            // Sound first, as when closing; no new `save`. Pause and mains-with-`onlyOnBattery`
            // keep it off, as for every other close.
            actions = []
            let suppressed = closingSuppressed(settings: settings, onMains: env.onMains(), now: env.now())
            if lidClosed && !suppressed {
                if audioAvailable {
                    actions.append(.muteAll)
                    mutedAgain = true
                }
                // A radio the user took over (`wasOn == false`) stays on: it belongs to the user now.
                if saved?.wifi?.wasOn != false { actions.append(.setWiFi(false)) }
                if saved?.bluetooth?.wasOn != false { actions.append(.setBluetooth(false)) }
            }
        } else {
            let now = env.now()
            let closing = needsCurrent(event, lidClosed: lidClosed)
            var wantAudio = false
            if !settings.keepMuted && !event.isAudioDeviceAdded {
                wantAudio = (closing && audioAvailable) || saved?.openAudio(now: now).isEmpty == false
            }
            let current = await readCurrent(radios: closing, audio: wantAudio)
            let situation = Situation(
                lidClosed: lidClosed, causesSleep: lid?.causesSleep ?? true, awake: work.awake,
                audioAvailable: audioAvailable, externalDisplays: env.externalDisplays(),
                now: now, settings: settings, saved: saved, current: current,
                onMains: env.onMains())
            actions = decide(event, situation)
            if !audioAvailable, actions.contains(where: \.isSave) {
                log.notice("audio skipped: not available now (dark wake)")
            }
        }
        log.notice("event \(Self.describe(event)): \(actions.map(Self.describe).joined(separator: ", "))")
        await execute(actions)
        if mutedAgain { await reopenAudioEntries() }
    }

    /// The sound was muted again after a cut-short restore that had already marked its entries as
    /// restored. Their values are still the ones from before the first close, so open them again for
    /// the next restore.
    private func reopenAudioEntries() async {
        guard let current = saved, current.audio.contains(where: \.restored) else { return }
        let next = current.reopeningAudio()
        saved = next
        await persist("update") { [store] in try store.write(next) }
    }

    private func needsCurrent(_ event: Event, lidClosed: Bool) -> Bool {
        switch event {
        case .lidClosed, .started: true
        case .willSleep: lidClosed
        default: false
        }
    }

    /// `radioLimit` replaces the limits of a close read for each radio (the hand-switch check).
    private func readCurrent(radios readRadios: Bool, audio readAudio: Bool,
                             radioLimit: TimeInterval? = nil) async -> RadioState {
        var state = RadioState(wifi: .missing, bluetooth: .missing)
        if readRadios {
            let since = sinceWillSleep()
            let wifiLimit = radioLimit ?? TimeBudget.wifiLimit(switchingOn: false, sinceWillSleep: since)
            let bluetoothLimit = radioLimit ?? TimeBudget.bluetoothLimit(switchingOn: false, sinceWillSleep: since)
            state.wifi = await timedCall(limit: wifiLimit) { [radios] in radios.readWiFi() } ?? .unreadable
            state.bluetooth = await offload { [radios] in radios.readBluetooth(timeout: bluetoothLimit) }
        }
        if readAudio {
            // A device list that does not arrive in time counts as no devices.
            state.audio = await timedCall(limit: TimeBudget.muteLimit) { [audio] in audio.outputDevices() } ?? []
        }
        return state
    }

    // MARK: - Hand switching in clamshell mode

    /// The poll runs only while the Mac is awake with the lid closed and the saved state active
    /// (clamshell with an external display): there the user can switch a radio by hand. Asleep
    /// nothing runs, so it never wakes the Mac. The first read comes a full delay after the
    /// close has finished, because a radio that wifinap just switched off can still read "on" for a moment.
    private func updateTakeOverTimer() {
        guard awake, saved?.active == true, env.lid()?.closed == true else {
            stopTakeOverTimer()
            return
        }
        guard takeOverTimer == nil else { return }
        let first = takeOverFirstDelay
        let interval = takeOverInterval
        takeOverTimer = Task { @MainActor [weak self] in
            var delay = first
            while true {
                do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { return }
                guard let self else { return }
                if Task.isCancelled { return }
                self.enqueueTakeOverCheck()
                delay = interval
            }
        }
    }

    private func stopTakeOverTimer() {
        takeOverTimer?.cancel()
        takeOverTimer = nil
    }

    private func enqueueTakeOverCheck() {
        guard !pending.contains(where: { $0.event == nil }) else { return }
        pending.append(Work(event: nil, awake: awake))
        drain()
    }

    /// Runs on the queue, so never beside a close or a restore. Checks the conditions again: the
    /// check may have waited behind an event that changed them.
    private func takeOverCheck() async {
        guard awake, let current = saved, current.active, env.lid()?.closed == true,
              current.wifi?.wasOn == true || current.bluetooth?.wasOn == true else { return }
        // Short limit: this check shares the queue with power events, and a hanging adapter must
        // not hold up a waiting lid-open or wake. A read that misses it is "unreadable": no
        // takeover, the next check follows at the normal interval.
        let reading = await readCurrent(radios: true, audio: false, radioLimit: TimeBudget.handCheckReadLimit)
        // Re-read after the await: a `WillSleep` may have come in meanwhile.
        guard awake, let latest = saved else { return }
        let seen = seenOff.noting(reading)
        seenOff = seen
        guard let taken = takeOver(latest, current: reading, seenOff: seen) else { return }
        saved = taken.state
        await persist("update") { [store] in try store.write(taken.state) }
        if taken.wifi { log.notice("wifi taken over by hand: switched on while closed, a restore leaves it alone") }
        if taken.bluetooth { log.notice("bluetooth taken over by hand: switched on while closed, a restore leaves it alone") }
    }

    // MARK: - Actions

    private func execute(_ actions: [Action]) async {
        executingRestore = actions.contains(where: \.isFinishRadios)
        defer {
            executingRestore = false
            abortRestore = false
        }
        for action in actions {
            if executingRestore && abortRestore {
                log.notice("restore cut short: system is going to sleep, switching off again")
                forceOffAfterAbort = true
                return
            }
            switch action {
            case .save(let state):
                saved = state
                seenOff = SeenOff()
                await persist("save") { [store] in try store.write(state) }
                log.notice("saved state: wifi=\(Self.describe(state.wifi)) bluetooth=\(Self.describe(state.bluetooth))")
            case .muteAll:
                await muteAll()
            case .restoreAudio(let entries):
                await restoreAudio(entries)
            case .setWiFi(let on):
                await switchWiFi(on)
            case .setBluetooth(let on):
                await switchBluetooth(on)
            case .finishRadios(let date):
                guard let current = saved else { break }
                noteUnknown("wifi", current.wifi)
                noteUnknown("bluetooth", current.bluetooth)
                let next = current.afterRestoringRadios(at: date)
                saved = next
                await persist("update") { [store] in try store.write(next) }
            case .deleteSaved:
                saved = nil
                await persist("delete") { [store] in try store.delete() }
            }
        }
    }

    private func muteAll() async {
        let log = self.log
        let result = await timedCall(limit: TimeBudget.muteLimit, late: { late in
            log.notice("audio mute finished late: muted \(late.muted), failed \(late.failed)")
        }) { [audio] in audio.muteAll() }
        guard let result else {
            log.error("audio mute: no answer within \(Int(TimeBudget.muteLimit * 1000)) ms, sound may be incomplete, going on")
            return
        }
        log.notice("audio muted: \(result.muted) device(s)")
        if result.failed > 0 { log.error("audio mute failed for \(result.failed) device(s)") }
    }

    private func restoreAudio(_ entries: [AudioEntry]) async {
        let restored = await timedCall(limit: TimeBudget.adapterLimit) { [audio] in audio.restore(entries) }
        guard let restored else {
            log.error("audio restore: no answer within \(Int(TimeBudget.adapterLimit * 1000)) ms, going on")
            return
        }
        log.notice("audio restored: \(restored.count) of \(entries.count) device(s)")
        if let current = saved {
            let next = current.markingAudioRestored(uids: restored)
            saved = next
            await persist("update") { [store] in try store.write(next) }
        }
    }

    private func noteUnknown(_ module: String, _ entry: RadioEntry?) {
        if let entry, entry.wasOn == nil {
            log.notice("\(module) state unknown at lid close, left off")
        }
    }

    private enum Outcome: Sendable {
        case done
        case failed(String)
    }

    /// File change on a helper thread. A failure is logged and the service carries on with
    /// the state in memory.
    private func persist(_ what: String, _ body: @escaping @Sendable () throws -> Void) async {
        let outcome = await timedCall(limit: TimeBudget.adapterLimit) { () -> Outcome in
            do {
                try body()
                return .done
            } catch {
                return .failed(String(describing: error))
            }
        }
        switch outcome {
        case .done: break
        case .failed(let message): log.error("saved state \(what) failed: \(message); continuing with the state in memory")
        case nil: log.error("saved state \(what) timed out; continuing with the state in memory")
        }
    }

    private func switchWiFi(_ on: Bool) async {
        let limit = TimeBudget.wifiLimit(switchingOn: on, sinceWillSleep: sinceWillSleep())
        let log = self.log
        var attempts = 0
        var result: SwitchResult?
        repeat {
            if attempts > 0 {
                try? await Task.sleep(nanoseconds: UInt64(wifiRetryDelay * 1_000_000_000))
                if abortRestore {
                    // The system is going to sleep: no second switch-on, the abort path switches off.
                    log.notice("wifi on: second attempt skipped, system is going to sleep")
                    break
                }
            }
            attempts += 1
            result = await timedCall(limit: limit, late: { late in
                log.notice("wifi \(Self.word(on)) finished late: read back \(late.reading)")
            }) { [radios] in radios.setWiFi(on) }
            // Switching on that does not show "on" gets one more try (a cold start can take a moment).
        } while on && result?.succeeded != true && result?.reading != .missing && attempts < 2
        result?.attempts = attempts
        if !on, result?.reading == .off { seenOff.wifi = true }
        report("wifi", on: on, result, limit: limit)
    }

    private func switchBluetooth(_ on: Bool) async {
        let fullLimit = TimeBudget.bluetoothLimit(switchingOn: on, sinceWillSleep: sinceWillSleep())
        // Read at every switch: the grant can change while the service runs. Only an explicit
        // refusal stops the switch; the time spent here comes off the limit of the switch itself.
        let checkStart = Date()
        let grant = await offload { [radios] in radios.bluetoothAuthorization(timeout: fullLimit) }
        if grant.blocksSwitching {
            log.notice("bluetooth not authorized: \(grant.word), \(Self.word(on)) skipped")
            return
        }
        let limit = max(0.1, fullLimit - Date().timeIntervalSince(checkStart))
        if on {
            // Restoring has no deadline: wait for the whole switch-on. The adapter limits each
            // attempt itself and retries once (a cold start takes about 3 s).
            let result = await offload { [radios] in radios.setBluetooth(true, timeout: limit) }
            report("bluetooth", on: true, result, limit: limit)
            return
        }
        let log = self.log
        let result = await timedCall(limit: limit, late: { late in
            log.notice("bluetooth off finished late: read back \(late.reading)")
        }) { [radios] in radios.setBluetooth(false, timeout: limit) }
        if result?.reading == .off { seenOff.bluetooth = true }
        report("bluetooth", on: false, result, limit: limit)
    }

    private func report(_ module: String, on: Bool, _ result: SwitchResult?, limit: TimeInterval) {
        guard let result else {
            log.error("\(module) \(Self.word(on)): no answer within \(Int(limit * 1000)) ms, going on")
            return
        }
        if result.succeeded {
            let tries = result.attempts > 1 ? " (\(result.attempts) attempts)" : ""
            log.notice("\(module) \(Self.word(on)): read back \(result.reading)\(tries)")
        } else if result.reading == .missing {
            log.notice("\(module) \(Self.word(on)): \(result.error ?? "module missing")")
        } else {
            log.error("\(module) \(Self.word(on)) failed: read back \(result.reading), \(result.error ?? "unknown")")
        }
    }

    private nonisolated static func word(_ on: Bool) -> String { on ? "on" : "off" }

    private nonisolated static func describe(_ entry: RadioEntry?) -> String {
        guard let entry else { return "none" }
        return entry.wasOn.map(word) ?? "unknown"
    }

    /// The event as it goes into the log. Not the enum's default description: that would print the
    /// device UID of an added audio device, and a Bluetooth headphone's UID is its hardware address.
    nonisolated static func describe(_ event: Event) -> String {
        switch event {
        case .lidClosed(let causesSleep): "lidClosed(causesSleep: \(causesSleep))"
        case .lidOpened: "lidOpened"
        case .canSystemSleep: "canSystemSleep"
        case .willSleep: "willSleep"
        case .hasPoweredOn: "hasPoweredOn"
        case .started: "started"
        case .audioDeviceAdded: "audioDeviceAdded"
        case .uninstall: "uninstall"
        }
    }

    private nonisolated static func describe(_ action: Action) -> String {
        switch action {
        case .save: "save"
        case .muteAll: "muteAll"
        case .restoreAudio(let entries): "restoreAudio(\(entries.count))"
        case .setWiFi(let on): "setWiFi(\(on))"
        case .setBluetooth(let on): "setBluetooth(\(on))"
        case .finishRadios: "finishRadios"
        case .deleteSaved: "deleteSaved"
        }
    }
}

private extension Event {
    var isAudioDeviceAdded: Bool {
        if case .audioDeviceAdded = self { true } else { false }
    }
}

private extension Action {
    var isSave: Bool {
        if case .save = self { true } else { false }
    }

    var isFinishRadios: Bool {
        if case .finishRadios = self { true } else { false }
    }
}

/// Lets something happen once, until `reset()`. Used from the main actor and the write queue.
private final class OncePerPhase: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    /// `true` the first time after a reset.
    func first() -> Bool {
        lock.lock(); defer { lock.unlock() }
        defer { done = true }
        return !done
    }

    func reset() {
        lock.lock(); done = false; lock.unlock()
    }
}
