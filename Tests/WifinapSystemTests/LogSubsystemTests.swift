import Testing
@testable import WifinapSystem

@Suite struct LogSubsystemTests {
    @Test func subsystemMatchesBundleIdentifier() {
        #expect(logSubsystem == "net.muellerei.wifinap")
    }
}
