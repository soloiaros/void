import AppKit
import Testing
@testable import VoidCore

@Suite(.serialized) @MainActor struct FirstLookTests {
    let pasteboard = NSPasteboard(name: .init("void-test-\(UUID().uuidString)"))

    private func put(_ address: String?) {
        pasteboard.declareTypes([.URL, .html], owner: nil)
        if let address { pasteboard.setString(address, forType: .URL) }
    }

    private func wait(_ milliseconds: Int) async throws { try await Task.sleep(for: .milliseconds(milliseconds)) }

    @Test func keepsTheFirstAddressAfterItIsReplaced() async throws {
        let look = FirstLook(pasteboard)
        put("https://a.example/last-drag")
        look.start(after: pasteboard.changeCount)
        try await wait(30)
        #expect(look.address == nil && !look.isSettled, "what the last drag left behind doesn't count")
        put("https://a.example/picked-up")
        for _ in 0..<200 where look.address == nil { try await wait(1) }
        put("https://a.example/photo")
        try await wait(30)
        #expect(look.address == "https://a.example/picked-up" && look.isSettled)
        look.forget()
        #expect(look.address == nil && !look.isSettled)
    }

    @Test func settlesWithoutAnAddress() async throws {
        let look = FirstLook(pasteboard)
        look.start(after: pasteboard.changeCount)
        put(nil)
        look.look()
        #expect(look.isWaiting && !look.isSettled, "the address can still be on its way")
        try await wait(80)
        #expect(look.address == nil && look.isSettled && !look.isWaiting)
        // Too late to be the first one.
        put("https://a.example/late")
        look.look()
        #expect(look.address == nil)
    }
}
