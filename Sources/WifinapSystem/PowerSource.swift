import IOKit.ps

public enum PowerSource {
    /// Whether the Mac is powered from the mains. Macs without a battery report the mains.
    /// A source that cannot be read counts as battery: better to switch off than to leave it on.
    public static func onMains() -> Bool {
        guard let type = IOPSGetProvidingPowerSourceType(nil)?.takeRetainedValue() else { return false }
        return (type as String) == kIOPMACPowerKey
    }
}
