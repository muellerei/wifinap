import Foundation

/// Single-instance lock: `flock` on a file opened with `O_CLOEXEC`. The lock ends with the
/// process, and no child process inherits it.
final class RunLock: @unchecked Sendable {
    let descriptor: Int32

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit { close(descriptor) }

    private static func open(_ path: String) throws -> Int32 {
        let fd = Foundation.open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return fd
    }

    /// `nil` when another holder has the lock.
    static func tryAcquire(path: String) throws -> RunLock? {
        let fd = try open(path)
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { return RunLock(descriptor: fd) }
        let busy = errno == EWOULDBLOCK
        close(fd)
        if busy { return nil }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    /// Waits until the lock is free instead of giving up: with `KeepAlive` the system would
    /// restart a rejected instance endlessly. `onWait` runs once when the lock is taken.
    static func acquire(path: String, onWait: () -> Void) throws -> RunLock {
        let fd = try open(path)
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { return RunLock(descriptor: fd) }
        onWait()
        while flock(fd, LOCK_EX) != 0 {
            guard errno == EINTR else {
                let code = POSIXErrorCode(rawValue: errno) ?? .EIO
                close(fd)
                throw POSIXError(code)
            }
        }
        return RunLock(descriptor: fd)
    }
}
