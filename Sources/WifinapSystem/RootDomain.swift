import IOKit

/// Registry entry `IOPMrootDomain`, the source of lid and capability values.
enum RootDomain {
    /// Caller releases the returned service with `IOObjectRelease`.
    static func service() -> io_service_t {
        IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    }

    static func property(_ key: String) -> CFTypeRef? {
        let service = service()
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
    }
}
