import Foundation

/// The program's version: `CFBundleShortVersionString` of the Info.plist the linker embeds.
public enum ProgramVersion {
    /// `nil` when the program carries no Info.plist or the value is missing or empty.
    public static var current: String? { read(from: Bundle.main.infoDictionary ?? [:]) }

    static func read(from info: [String: Any]) -> String? {
        guard let value = info["CFBundleShortVersionString"] as? String, !value.isEmpty else { return nil }
        return value
    }
}
