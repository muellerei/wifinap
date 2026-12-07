import Foundation
import WifinapCore

/// `wifinap run`: takes the single-instance lock, starts the service and hands the main
/// thread to the run loop. Does not return.
public enum Run {
    @MainActor
    public static func start() -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        let directory = Paths.supportDirectory()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let lock = try prepareRun(acquireLock: {
                try RunLock.acquire(path: Paths.lockFile(in: directory).path) {
                    print("waiting for running instance")
                }
            }, migrate: {
                // The real domains are named here and nowhere else, so no test can reach them.
                if let legacy = UserDefaults(suiteName: legacyBundleIdentifier) {
                    migrateSettings(from: legacy, to: .standard) {
                        UserDefaults.standard.removePersistentDomain(forName: legacyBundleIdentifier)
                    }
                }
            })
            runForever(directory: directory, lock: lock)
        } catch {
            FileHandle.standardError.write(Data("wifinap run: \(error)\n".utf8))
            exit(1)
        }
    }

    @MainActor
    private static func runForever(directory: URL, lock: RunLock) -> Never {
        let service = RunService(radios: SystemRadios(), audio: CoreAudioOutputs(), store: StateStore(directory: directory),
                                 environment: .system, log: SystemRunLogger())
        service.loadSleepRecord()
        let events = PowerEvents(handler: { service.handle($0) }, onRaw: { service.handleRaw($0) })
        service.acknowledgeWillSleep = { events.acknowledgeWillSleep() }
        do {
            try events.start()
        } catch {
            FileHandle.standardError.write(Data("wifinap run: \(error)\n".utf8))
            exit(1)
        }
        let watcher = AudioDeviceWatcher { uid in
            DispatchQueue.main.async { MainActor.assumeIsolated { service.handle(.audioDeviceAdded(uid: uid)) } }
        }
        watcher.start()
        service.start()
        // The lock must be named here, after a call that returns: an optimized build drops the
        // lifetime end of `withExtendedLifetime` around a closure that never returns, and the
        // lock was released right after start (measured: `status` reported "not running").
        withExtendedLifetime((service, events, watcher, lock)) { RunLoop.main.run() }
        exit(0)
    }
}
