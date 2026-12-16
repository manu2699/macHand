import Testing
@testable import AndMacCore

@Suite struct MacTwinsTests {
    @Test func coveredWhenTheMacAppIsOpen() {
        #expect(MacTwins.isCovered(package: "com.whatsapp", running: ["net.whatsapp.WhatsApp", "com.apple.finder"]))
        #expect(MacTwins.isCovered(package: "org.telegram.messenger", running: ["org.telegram.desktop"]))
    }

    @Test func notCoveredWhenTheMacAppIsClosedOrUnknown() {
        #expect(!MacTwins.isCovered(package: "com.whatsapp", running: ["com.apple.finder"]))
        #expect(!MacTwins.isCovered(package: "com.example.unknown", running: ["net.whatsapp.WhatsApp"]))
    }
}
