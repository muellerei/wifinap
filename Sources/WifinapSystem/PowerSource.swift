import IOKit.ps

public enum PowerSource {
    /// Whether the Mac is powered from the mains. Macs without a battery report the mains.
    /// A source that cannot be read counts as battery: better to switch off than to leave it on.
    public static func onMains() -> Bool {
        // The header documents the snapshot from `IOPSCopyPowerSourcesInfo` as the argument, and the
        // result follows the Get rule: it belongs to the snapshot, so it is not released here.
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() else { return false }
        return (type as String) == kIOPMACPowerKey
    }
}
