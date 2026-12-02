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
            let lock = try RunLock.acquire(path: directory.appendingPathComponent("run.lock").path) {
                print("waiting for running instance")
            }
            // Held until the process ends.
            withExtendedLifetime(lock) { runForever(directory: directory) }
        } catch {
            FileHandle.standardError.write(Data("wifinap run: \(error)\n".utf8))
            exit(1)
        }
    }

    @MainActor
    private static func runForever(directory: URL) -> Never {
        let service = RunService(radios: SystemRadios(), audio: CoreAudioOutputs(), store: StateStore(directory: directory),
                                 environment: .system, log: SystemRunLogger())
        let events = PowerEvents { service.handle($0) }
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
        withExtendedLifetime((service, events, watcher)) { RunLoop.main.run() }
        exit(0)
    }
}
