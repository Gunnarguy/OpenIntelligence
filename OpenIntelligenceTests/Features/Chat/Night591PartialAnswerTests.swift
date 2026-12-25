//
//  Night591PartialAnswerTests.swift
//  OpenIntelligenceTests
//
//  An answer that was stopped, or that an error cut off, says it's partial wherever its text goes (5.9.1). Through 5.9 a
//  stopped answer never said so, and neither did one an error cut off once it was long enough to pass for whole. Not
//  covered: how the bubble draws the line, which is the one a short partial answer had already.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591PartialAnswerTests: XCTestCase {
    private let long =
        "The lease runs for twelve months from the first of March and renews by itself unless a party ends it [S1]. "
        + "Rent is due on the first of each month, and a late fee of forty dollars applies after the fifth [S2]. The deposit "
        + "is two months of rent, held in a separate account until the end of the lease"

    func testEveryPartialAnswerSaysSo() {
        XCTAssertEqual(ChatScreen.partialAnswer(long), long + "\n\n*(Partial answer)*", "stopped")
        XCTAssertEqual(
            ChatScreen.partialAnswer(long, because: "You're offline. Reconnect and try again."),
            long + "\n\n*(Partial answer. You're offline. Reconnect and try again.)*", "cut off by an error")
        XCTAssertEqual(ChatScreen.partialAnswer(" On the \n"), "On the\n\n*(Partial answer)*")
        XCTAssertNil(ChatScreen.partialAnswer(" \n", because: "You're offline."))
    }

    func testTheMarkGoesWithTheTextEverywhere() throws {
        let question = ChatMessage(role: .user, content: "What does the lease say?")
        let partial = ChatMessage(role: .assistant, content: try XCTUnwrap(ChatScreen.partialAnswer(long)))

        let saved = try JSONDecoder().decode(
            ChatMessage.self, from: JSONEncoder().encode(partial.sanitizedForPersistence()))
        XCTAssertTrue(saved.content.hasSuffix("*(Partial answer)*"), "after a relaunch")
        XCTAssertTrue(AnswerShareFormatter.copyText(for: saved).contains("(Partial answer)"), "Copy")
        XCTAssertTrue(AnswerShareFormatter.shareText(for: saved).contains("(Partial answer)"), "Share")
        XCTAssertTrue(ConversationExporter.plain(saved.content).contains("(Partial answer)"), "the PDF")
        for format in [ConversationExporter.Format.markdown, .jsonLines] {
            let exported = ConversationExporter.data(messages: [question, saved], title: nil, format: format)
            XCTAssertTrue(String(decoding: exported, as: UTF8.self).contains("(Partial answer)"), "\(format)")
        }
        XCTAssertTrue(
            ConversationContextRules.usableEarlierMessages([question, saved], documentsChangedAt: nil).isEmpty,
            "the next question was given a partial answer as a whole one")
    }
}
