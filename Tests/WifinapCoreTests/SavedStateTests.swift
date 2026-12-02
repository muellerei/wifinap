import Foundation
import Testing
@testable import WifinapCore

@Suite struct SavedStateTests {
    let t0 = Date(timeIntervalSince1970: 1_796_000_000)

    func state(wifi: RadioEntry? = RadioEntry(wasOn: true),
               bluetooth: RadioEntry? = RadioEntry(wasOn: nil),
               restoredAt: Date? = nil,
               audio: [AudioEntry] = [AudioEntry(uid: "BuiltInSpeakerDevice", muted: false, volume: 0.1875, restored: false)]
    ) -> SavedState {
        SavedState(active: true, savedAt: t0, restoredAt: restoredAt, wifi: wifi, bluetooth: bluetooth, audio: audio)
    }

    func json(_ s: SavedState) throws -> String {
        String(decoding: try s.encoded(), as: UTF8.self)
    }

    @Test func versionIsOne() {
        #expect(state().version == 1)
    }

    @Test func unknownRadioEncodesExplicitNull() throws {
        let text = try json(state())
        #expect(text.contains("\"bluetooth\":{\"wasOn\":null}"))
        #expect(text.contains("\"restoredAt\":null"))
    }

    @Test func missingModuleOmitsKey() throws {
        let text = try json(state(bluetooth: nil))
        #expect(!text.contains("bluetooth"))
        #expect(text.contains("\"wifi\":{\"wasOn\":true}"))
    }

    @Test func datesUseIso8601() throws {
        let text = try json(state())
        #expect(text.contains("\"savedAt\":\"2026-11-30T00:53:20Z\""))
    }

    @Test(arguments: [true, false])
    func roundTrip(missingBluetooth: Bool) throws {
        let original = state(bluetooth: missingBluetooth ? nil : RadioEntry(wasOn: nil), restoredAt: t0)
        let back = try SavedState.decode(from: original.encoded())
        #expect(back == original)
        #expect((back.bluetooth == nil) == missingBluetooth)
    }

    @Test func decodesDocumentedForm() throws {
        let text = """
        {"version":1,"active":true,"savedAt":"2026-12-02T22:41:07Z","restoredAt":null,
         "wifi":{"wasOn":true},"bluetooth":{"wasOn":null},
         "audio":[{"uid":"BuiltInSpeakerDevice","muted":false,"volume":0.1875,"restored":false}]}
        """
        let s = try SavedState.decode(from: Data(text.utf8))
        #expect(s.active)
        #expect(s.wifi == RadioEntry(wasOn: true))
        #expect(s.bluetooth == RadioEntry(wasOn: nil))
        #expect(s.restoredAt == nil)
        #expect(s.audio.count == 1)
    }

    @Test func openAudioWindow() {
        func open(_ restoredAt: Date?, restored: Bool = false) -> Int {
            let a = AudioEntry(uid: "u", muted: true, volume: 0.5, restored: restored)
            return state(restoredAt: restoredAt, audio: [a]).openAudio(now: t0).count
        }
        #expect(open(t0.addingTimeInterval(-9 * 60)) == 1)
        #expect(open(t0.addingTimeInterval(-11 * 60)) == 0)
        #expect(open(nil) == 1)
        #expect(open(nil, restored: true) == 0)
        #expect(open(t0.addingTimeInterval(-9 * 60), restored: true) == 0)
    }

    @Test func afterRestoringDropsRadiosKeepsAudio() {
        let later = t0.addingTimeInterval(30)
        let done = state().afterRestoringRadios(at: later)
        #expect(!done.active)
        #expect(done.wifi == nil)
        #expect(done.bluetooth == nil)
        #expect(done.restoredAt == later)
        #expect(done.audio == state().audio)
        #expect(done.savedAt == t0)
    }
}
