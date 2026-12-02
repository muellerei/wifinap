import Foundation
import Testing
@testable import WifinapSystem

@Suite struct RunLockTests {
    func lockPath() throws -> String {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wifinap-lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("run.lock").path
    }

    @Test func secondHolderIsRejectedWhileFirstLives() throws {
        let path = try lockPath()
        let first = try RunLock.tryAcquire(path: path)
        #expect(first != nil)
        #expect(try RunLock.tryAcquire(path: path) == nil)
        withExtendedLifetime(first) {}
    }

    @Test func lockIsFreeAfterHolderEnds() throws {
        let path = try lockPath()
        var first = try RunLock.tryAcquire(path: path)
        #expect(first != nil)
        first = nil
        #expect(try RunLock.tryAcquire(path: path) != nil)
    }

    @Test func descriptorIsClosedOnExec() throws {
        let lock = try #require(try RunLock.tryAcquire(path: try lockPath()))
        let flags = fcntl(lock.descriptor, F_GETFD)
        #expect(flags >= 0)
        #expect(flags & FD_CLOEXEC != 0)
    }

    @Test func acquireWaitsAndTakesOverWhenFirstEnds() throws {
        let path = try lockPath()
        var first = try RunLock.tryAcquire(path: path)
        #expect(first != nil)
        let waiting = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        let acquired = LockedFlag()
        Thread.detachNewThread {
            let lock = try? RunLock.acquire(path: path) { waiting.signal() }
            acquired.set(lock != nil)
            finished.signal()
            withExtendedLifetime(lock) {}
        }
        #expect(waiting.wait(timeout: .now() + 2) == .success)
        #expect(acquired.value == false)
        first = nil
        #expect(finished.wait(timeout: .now() + 2) == .success)
        #expect(acquired.value == true)
    }
}

final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func set(_ value: Bool) { lock.lock(); flag = value; lock.unlock() }
    var value: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}
