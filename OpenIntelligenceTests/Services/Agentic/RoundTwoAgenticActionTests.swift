//
//  RoundTwoAgenticActionTests.swift
//  OpenIntelligenceTests
//
//  What the Siri and Shortcuts actions say and show (found 2026-12-24): the document's own "#" and "*" stay, a long
//  answer isn't called whole on screen, and a claim's "no" is read in its own language.
//

import AppIntents
import CryptoKit
import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoAgenticActionTests: XCTestCase {
    func testOnlyMarkdownMarksComeOffTheCardAndTheSpokenAnswer() throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip("needs iOS 26") }
        for (answer, plain) in [
            ("**Rent** is due on the *5th*.", "Rent is due on the 5th."),
            ("Invoice #12345 is for C# work, and 2*3 is 6.", "Invoice #12345 is for C# work, and 2*3 is 6."),
            ("## Costs\n* **Rent:** $1,200\n- Deposit", "Costs\n- Rent: $1,200\n- Deposit"),
            ("***Both***, and `code`.", "Both, and code."),
            ("保証期間は**3年**です。", "保証期間は3年です。"),
            ("Rated 4* and 5* hotels, 2**3 rooms and 4**5 beds.", "Rated 4* and 5* hotels, 2**3 rooms and 4**5 beds."),
        ] {
            XCTAssertEqual(AnswerCardSnippetView.shown(answer), plain)
            XCTAssertEqual(AskActionRunner.spoken(answer), plain)
        }
    }

    func testALongSpokenAnswerSaysOnlyItsStartIsOnScreen() throws {
        guard #available(iOS 26.0, macOS 26.0, *) else { throw XCTSkip("needs iOS 26") }
        let spoken = AskActionRunner.spoken(String(repeating: "The rent is due. ", count: 60))
        XCTAssertTrue(spoken.hasSuffix("... The start of the answer is on screen."), spoken)
        XCTAssertFalse(AskActionRunner.spoken("The rent is due.").contains("on screen"))
    }

    // MARK: - Check a Claim

    func testAClaimIsHeldAgainstItsPassageInItsOwnLanguage() {
        for (claim, sentence) in [
            ("O prazo do contrato é de 30 dias.", "O prazo previsto no contrato é de 30 dias."),
            ("Rauchen ist verboten.", "Rauchen ist nicht erlaubt."),
            ("Die Miete beträgt höchstens 500 Euro.", "Die Miete darf 500 Euro nicht überschreiten."),
            ("Le loyer est de 500 euros au maximum.", "Le loyer ne doit pas dépasser 500 euros."),
            ("Pets are not allowed in the apartment.", "Haustiere sind in der Wohnung nicht erlaubt."),
        ] {
            XCTAssertFalse(ClaimCheck.negationDiffers(claim, sentence), claim)
        }
        for (claim, sentence) in [
            ("Animais são permitidos.", "Animais não são permitidos."),
            ("Haustiere sind erlaubt.", "Haustiere sind nicht erlaubt."),
            ("Les animaux sont autorisés.", "Les animaux ne sont pas autorisés."),
        ] {
            XCTAssertTrue(ClaimCheck.negationDiffers(claim, sentence), claim)
        }
    }

    func testNoStaysANegationInSpanishItalianAndEnglish() {
        for (claim, sentence) in [
            ("Se permiten mascotas en el apartamento.", "No se permiten mascotas en el apartamento."),
            ("Il contratto prevede una penale.", "Il contratto non prevede una penale."),
            ("A pet is allowed.", "No pets."), ("There is a deposit.", "There is no deposit."),
        ] {
            XCTAssertTrue(ClaimCheck.negationDiffers(claim, sentence), claim)
        }
    }

    // MARK: - Add to Library

    /// The hash the plan check looks a file up by is the one its document keeps, from data and from a file on disk.
    func testAFileIsRecognisedByTheHashItsDocumentKeeps() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = Data("The gate code is 4417.".utf8)
        let url = folder.appendingPathComponent("Gate.txt")
        try data.write(to: url)
        let expected = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(IntentSupport.contentHash(of: IntentFile(data: data, filename: "Gate.txt")), expected)
        XCTAssertEqual(IntentSupport.contentHash(of: IntentFile(fileURL: url)), expected)
        XCTAssertNil(IntentSupport.contentHash(of: IntentFile(fileURL: folder.appendingPathComponent("Gone.txt"))))
    }
}
