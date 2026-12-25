import Foundation
import Testing
@testable import VoidCore

@Suite struct FirstWindowTests {
    private func window(installed: Bool = false, temporary: Bool = false, seen: Bool = false, back: Bool = false) -> FirstWindow {
        .choose(isInstalled: installed, isTemporary: temporary, welcomeSeen: seen, isBack: back)
    }

    @Test func asksToBeInstalledFirst() {
        #expect(window(temporary: true) == .install)
        #expect(window(temporary: true, seen: true) == .install)
        #expect(window() == .install)
        #expect(window(seen: true) == .nothing) // told before to stay where it is
        #expect(window(installed: true) == .welcome)
        #expect(window(installed: true, seen: true) == .nothing)
    }

    @Test func goesOnWhereItWasAfterScreenRecordingIsTurnedOn() {
        #expect(window(temporary: true, back: true) == .welcome)
        #expect(window(installed: true, back: true) == .welcome)
        #expect(window(temporary: true, seen: true, back: true) == .permissions)
        #expect(window(installed: true, seen: true, back: true) == .permissions)
    }

    @MainActor @Test func remembersThePageOfTheWelcome() throws {
        let name = "void-first-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let before = VoidSettings(defaults: defaults)
        #expect(before.welcomeStep == 0 && !before.awaitsScreen)
        before.welcomeStep = 2
        before.awaitsScreen = true
        let after = VoidSettings(defaults: defaults)
        #expect(after.welcomeStep == 2 && after.awaitsScreen)
    }
}
