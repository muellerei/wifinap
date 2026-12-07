/// Bundle identifier of the program (equals `CFBundleIdentifier` in `Support/Info.plist`).
/// Everything named after it derives from here: log subsystem, LaunchAgent label, queue labels,
/// the defaults domain.
public let bundleIdentifier = "io.github.muellerei.wifinap"

/// The identifier of 0.1.0-beta.1, kept only to move an existing installation over: its
/// settings are taken over into the current defaults domain, its LaunchAgent is unloaded and
/// its plist removed. Taking over the settings ends at 0.2.0 at the earliest; unloading and
/// removing the old plist stays for good, because `uninstall` would otherwise hang for anyone
/// who never ran `install` under the old name.
public let legacyBundleIdentifier = "net.muellerei.wifinap"
