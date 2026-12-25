//
//  SecondRoundFixesTests.swift
//  OpenIntelligenceTests
//
//  Defects found in 5.9's code on 2026-12-24 that lost text or stopped the app: a line that starts with "#" and is no
//  heading froze the chat, an answer lost its last list item or table row, and a direct answer gave half of a range.
//  Different sentences in Japanese or Russian were taken for repeats, and rows read outside a table were dropped.
//  And a conversation continued on another device: its turns are kept. Not covered: two real devices.
//  The conversation tests use the app's own store, so never run this class on the Mac.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class SecondRoundFixesTests: XCTestCase {
    // MARK: The chat

    /// Each of these ran without end through 5.9. The time limit that would show it works only in a run started with
    /// `-test-timeouts-enabled YES`; without that a failure here is a run that never ends.
    func testALineThatStartsWithANumberSignAndIsNoHeadingEnds() {
        executionTimeAllowance = 60
        let lines = ["#1 question: when is the lease up?", "What does this say?\n#budget", "#hashtag", "###", "#include <a>"]
        for text in lines {
            XCTAssertFalse(MarkdownParserTesting.blockSummary(text, promotesLabelBullets: false).isEmpty, text)
        }
        XCTAssertEqual(
            MarkdownParserTesting.blockSummary("A list:\n- one\n#2 is next", promotesLabelBullets: false),
            ["p: A list:", "ul: one", "p: #2 is next"])
        XCTAssertEqual(MarkdownParserTesting.blockSummary("# Title\ntext", promotesLabelBullets: false), ["h1: Title", "p: text"])
    }

    // MARK: An answer's end

    func testAnAnswersLastListItemAndTableRowAreComplete() {
        XCTAssertTrue(RAGService.endsOnListItemOrTableRow("1. Hold the button\n2. Wait\n3. Release the button"))
        XCTAssertTrue(RAGService.endsOnListItemOrTableRow("- Pet fee: $300.00\n- Parking: $75"))
        XCTAssertTrue(RAGService.endsOnListItemOrTableRow("| Fee | Cost |\n|---|---|\n| Parking | $75 |"))
        XCTAssertFalse(RAGService.endsOnListItemOrTableRow("The fee is $300 and the"))
        XCTAssertFalse(RAGService.endsOnListItemOrTableRow("1. Hold the button.\n2."))
        XCTAssertFalse(RAGService.endsOnListItemOrTableRow("| Fee | Co"))
    }

    func testAFullStopOfAnotherScriptEndsAnAnswer() {
        for text in ["保証期間は二年です。", "¿Cuándo vence?", "वारंटी दो साल की है।", "ما هي المدة؟"] {
            XCTAssertTrue(RAGService.hasResponseTerminalBoundary(text), text)
        }
        XCTAssertFalse(RAGService.hasResponseTerminalBoundary("保証期間は二年"))
    }

    // MARK: A direct answer

    func testAValueCutOutOfALongerNumberIsNoticed() {
        for before in ["pressure: 30-", "opening 3/", "weight 1,", "opening 1 1/", "from 30 to ", "relief: -", "12 "] {
            XCTAssertTrue(SpecificationExtractor.startsInsideNumber(before), before)
        }
        for before in ["capacity: ", "| ", "- ", "holds ", "(", "Oil: about "] {
            XCTAssertFalse(SpecificationExtractor.startsInsideNumber(before), before)
        }
    }

    func testTwoThingsAmountsInOneRowAreATieAndOneAmountInTwoUnitsIsNot() {
        XCTAssertTrue(SpecificationExtractor.isTieBetweenAmounts([("5 kg", 0.7), ("7 kg", 0.7)]))
        XCTAssertFalse(SpecificationExtractor.isTieBetweenAmounts([("5.8 qt", 0.7), ("5.5 L", 0.7)]))
        XCTAssertFalse(SpecificationExtractor.isTieBetweenAmounts([("5 kg", 0.7), ("7 kg", 0.6)]))
        XCTAssertFalse(SpecificationExtractor.isTieBetweenAmounts([("5 kg", 0.7), ("5kg", 0.7)]))
    }

    // MARK: Repeats, in any script

    func testDifferentSentencesOfAnotherScriptAreNotRepeats() {
        let sentences = ["保証期間は二年です。[S1]", "返品は三十日以内です。[S1]", "Гарантия два года. [S1]", "Возврат тридцать дней. [S1]"]
        XCTAssertEqual(Set(sentences.map(AnswerSentenceSplitter.repeatKey)).count, 4)
        XCTAssertEqual(AnswerSentenceSplitter.repeatKey("The fee is $300."), AnswerSentenceSplitter.repeatKey("the fee is $300"))
        for label in ["[S1]", "[S1] [S12]", "12."] {
            XCTAssertEqual(AnswerSentenceSplitter.repeatKey(label), "", label)
        }
    }

    // MARK: Text on a page with a table

    func testRowsReadOutsideATableAreKeptAndItsOwnWordsAreNot() {
        let processor = DocumentProcessor()
        let row = "Older adults | 4.83 (4.15-5.62) | 1.38 (1.26-1.50) | 1333 | Younger adults | 2.10 (1.90-2.31) | 988"
        XCTAssertNotNil(processor.sanitizeStructuredNarrativeText(row, tableWords: ["fee", "300"], edgeLines: (0, 0)))
        XCTAssertNil(
            processor.sanitizeStructuredNarrativeText(
                row, tableWords: Set(DocumentProcessor.wordsForTableCheck(row)), edgeLines: (0, 0)))
        let prose = "The dose for a child is given in row 4 of the schedule, and a nurse checks it before each visit to the ward."
        XCTAssertNotNil(processor.sanitizeStructuredNarrativeText(prose, tableWords: ["fee"], edgeLines: (0, 0)))
    }

    // MARK: A conversation continued on another device

    private func message(_ role: ChatMessage.Role, _ text: String, _ time: TimeInterval) -> ChatMessage {
        ChatMessage(role: role, content: text, timestamp: Date(timeIntervalSinceNow: time))
    }

    func testTurnsAddedOnAnotherDeviceStayWhenTheOpenCopyIsSaved() throws {
        let engine = RAGService()
        let library = UUID()
        let mine = [message(.user, "On the phone", -100), message(.assistant, "First answer", -90)]
        let thread = engine.persistChatHistory(mine, for: library)
        // Removes the library's folder and, unlike `deleteThread`, adds nothing to the deletion list other devices read.
        defer { engine.threadStore.deleteThreads(ofDeletedLibrary: library) }

        func continuedElsewhere(_ added: [ChatMessage], at time: TimeInterval) throws {
            var file = try engine.threadStore.getThread(id: thread, containerId: library)
            file.messages += added
            file.updatedAt = Date(timeIntervalSinceNow: time)
            try engine.threadStore.saveThread(file)
        }

        // A sync pass brought the other device's turn, and the app reads the conversation again.
        try continuedElsewhere([message(.user, "On the Mac", 10), message(.assistant, "Second answer", 11)], at: 12)
        engine.takeConversationsChangedElsewhere()
        XCTAssertEqual(
            engine.chatHistory(for: library).map(\.content), ["On the phone", "First answer", "On the Mac", "Second answer"])

        // The next one arrives while a question asked here is being answered: saving the answer keeps both, and the
        // answer stays with its question.
        var open = engine.chatHistory(for: library)
        open.append(message(.user, "Asked here", 20))
        engine.persistChatHistory(open, for: library, threadId: thread)
        try continuedElsewhere([message(.user, "Mac again", 30)], at: 31)
        engine.takeConversationsChangedElsewhere()
        open.append(message(.assistant, "Answered here", 40))
        engine.persistChatHistory(open, for: library, threadId: thread)
        XCTAssertEqual(
            try engine.threadStore.getThread(id: thread, containerId: library).messages.map(\.content),
            ["On the phone", "First answer", "On the Mac", "Second answer", "Asked here", "Answered here", "Mac again"])
    }

    /// Its question was sent before this device's last save and its answer after, and it reached this device later.
    func testATurnAskedElsewhereBeforeTheLastSaveHereIsKeptWhole() throws {
        let engine = RAGService()
        let library = UUID()
        let mine = [message(.user, "On the phone", -100), message(.assistant, "First answer", -90)]
        let thread = engine.persistChatHistory(mine, for: library)
        defer { engine.threadStore.deleteThreads(ofDeletedLibrary: library) }
        var file = try engine.threadStore.getThread(id: thread, containerId: library)
        file.messages += [message(.user, "On the Mac", -30), message(.assistant, "Second answer", 10)]
        file.updatedAt = Date(timeIntervalSinceNow: 12)
        try engine.threadStore.saveThread(file)

        engine.persistChatHistory(mine + [message(.user, "Asked here", 20)], for: library, threadId: thread)

        XCTAssertEqual(
            try engine.threadStore.getThread(id: thread, containerId: library).messages.map(\.content),
            ["On the phone", "First answer", "On the Mac", "Second answer", "Asked here"])
    }

    func testAMessageRemovedHereDoesNotComeBack() throws {
        let engine = RAGService()
        let library = UUID()
        let question = message(.user, "Question", -10)
        let answer = message(.assistant, "Answer", -9)
        let thread = engine.persistChatHistory([question, answer], for: library)
        defer { engine.threadStore.deleteThreads(ofDeletedLibrary: library) }
        // Another device adds a turn to the file that still holds the answer removed here, so the two are joined.
        var file = try engine.threadStore.getThread(id: thread, containerId: library)
        file.messages.append(message(.user, "On the Mac", 10))
        file.updatedAt = Date(timeIntervalSinceNow: 12)
        try engine.threadStore.saveThread(file)
        engine.persistChatHistory([question], for: library, threadId: thread, removing: [answer.id])
        XCTAssertEqual(
            try engine.threadStore.getThread(id: thread, containerId: library).messages.map(\.content),
            ["Question", "On the Mac"])
    }
}
