//
//  RoundTwoChatLinksTests.swift
//  OpenIntelligenceTests
//
//  A link in an answer opens at once only when its address can be read there. Text in a document can have the model
//  write a link that hides where it goes (2026-12-24). Not covered: the question the app asks before it opens others.
//

import XCTest

@testable import OpenIntelligence

final class RoundTwoChatLinksTests: XCTestCase {
    private func opensAtOnce(_ address: String, in text: String) throws -> Bool {
        AnswerLinks.opensAtOnce(try XCTUnwrap(URL(string: address)), in: text)
    }

    func testAnAddressThatCanBeReadOpensAtOnce() throws {
        XCTAssertTrue(try opensAtOnce("https://example.com/x", in: "See https://example.com/x."))
        XCTAssertTrue(try opensAtOnce("http://www.example.com", in: "See www.example.com, page 2"))
        XCTAssertTrue(try opensAtOnce("mailto:a@b.com", in: "Write to **a@b.com**."))
        XCTAssertTrue(try opensAtOnce("https://example.com/", in: "[https://example.com](https://example.com/)"))
        XCTAssertTrue(try opensAtOnce("https://example.com/caf%C3%A9", in: "At https://example.com/caf\u{e9} today"))
    }

    func testAHiddenAddressAsksFirst() throws {
        XCTAssertFalse(try opensAtOnce("https://a.example/?q=rent", in: "Your [bank](https://a.example/?q=rent) says"))
        XCTAssertFalse(
            try opensAtOnce("https://a.example", in: "[https://bank.example](https://a.example)"), "it shows another")
        XCTAssertFalse(try opensAtOnce("https://a.example/x", in: "[1]: https://a.example/x\nSee [here][1]"))
        XCTAssertFalse(try opensAtOnce("https://a.example/abc", in: "See https://a.example/ab"), "not all of it")
    }

    /// Each of these is drawn as "See source" and nothing else (parsed on macOS 27.2, 2026-12-24).
    func testAnAddressInAPartOfTheLinkThatIsNotDrawnAsksFirst() throws {
        for hidden in [
            #"[See source](https://a.example/x ") https://a.example/x ")"#,
            #"[See source](https://a.example/x ') https://a.example/x ')"#,
            #"[See source](https://a.example/x (a\) https://a.example/x ))"#,
        ] {
            XCTAssertFalse(try opensAtOnce("https://a.example/x", in: hidden), hidden)
        }
    }

    func testALinkWithOtherWordsAsksEvenWhenItsAddressIsElsewhere() throws {
        let address = "https://a.example/x"
        XCTAssertFalse(try opensAtOnce(address, in: "[See source](\(address)) is \(address)"))
        XCTAssertFalse(
            try opensAtOnce(address, in: "A ` mark\n\n[See source](\(address))\n\nand a ` mark\n\n\(address)"),
            "read whole, the two marks make the link code; the answer draws each block by itself")
    }

    func testAnAddressIsReadInEveryPartOfAnAnswer() throws {
        let answer = "## Links\n\n- https://a.example/1\n- **https://a.example/2**\n\n| Site | Page |\n|---|---|\n| https://a.example/3 | 4 |\n\n(https://a.example/4?a=1&b=2)"
        for address in ["https://a.example/1", "https://a.example/2", "https://a.example/3", "https://a.example/4?a=1&b=2"] {
            XCTAssertTrue(try opensAtOnce(address, in: answer), address)
        }
        XCTAssertTrue(
            try opensAtOnce("https://a.example/x", in: "[https://**a**.example/x](https://a.example/x)"), "partly bold")
    }

    func testAnotherAppsLinkAlwaysAsks() throws {
        XCTAssertFalse(try opensAtOnce("openintelligence://documents", in: "openintelligence://documents"))
    }
}
