import Foundation
import Testing
@testable import VoidCore

@Suite struct EarlyLookTests {
    private let photo = DropPayload(images: [OfferedImage(url: URL(string: "https://a.example/1.jpg")!)], link: URL(string: "https://a.example/post")!)
    private let link = DropPayload(link: URL(string: "https://a.example/1.jpg")!)

    /// Firefox: nothing, or only the address that was already asked for, is left once the button is up.
    @Test func fillsInWhatTheBrowserForgot() {
        var early = EarlyLook()
        early.keep(photo, count: 7)
        #expect(early.fuller(than: DropPayload(), count: 7) == photo)
        #expect(early.fuller(than: link, count: 7) == photo)
    }

    @Test func neverMixesUpTwoDrags() {
        var early = EarlyLook()
        early.keep(photo, count: 7)
        #expect(early.fuller(than: link, count: 8) == link)
        #expect(early.fuller(than: DropPayload(), count: 8).isEmpty)
        early.forget()
        #expect(early.fuller(than: DropPayload(), count: 7).isEmpty)
    }

    @Test func prefersTheLateReadingWhenItIsWhole() {
        var early = EarlyLook()
        early.keep(link, count: 7)
        #expect(early.fuller(than: photo, count: 7) == photo)
    }
}
