//
//  AnswersPromptTextTests.swift
//  OpenIntelligenceTests
//
//  The model reads a document's text as the document has it, and every answer follows the sampling a person chose.
//  Until 2026-12-24 accents were folded and web addresses cut before the model saw them, and answers built as a list
//  of claims ignored the sampling settings.
//  Not covered: the call that writes a list of claims, which needs the model.
//

import FoundationModels
import XCTest

@testable import OpenIntelligence

@MainActor
final class AnswersPromptTextTests: XCTestCase {
    func testAccentsAndAddressesReachTheModel() {
        let context = "Señor Muñoz pays 40 € at https://example.com/años. Größe: 12 µm."
        for system in [nil, "Answer from the excerpts."] as [String?] {
            let prompt = FoundationModelPromptCompiler.compilePrompt(
                prompt: "Who is Señor Muñoz?", context: context, systemPrompt: system, disableTools: true)
            XCTAssertTrue(prompt.contains(context), prompt)
            XCTAssertTrue(prompt.contains("Who is Señor Muñoz?"), prompt)
        }
    }

    func testTheSamplingChoiceReachesTheOptions() {
        var config = InferenceConfig()
        config.maxTokens = 300
        config.samplingStrategy = .greedy
        let greedy = AppleFoundationLLMService.generationOptions(for: config)
        XCTAssertEqual(greedy.maximumResponseTokens, 300)
        config.samplingStrategy = .topK
        config.topK = 20
        config.seed = 7
        XCTAssertNotEqual(AppleFoundationLLMService.generationOptions(for: config), greedy)
        #if compiler(>=6.4)
            let chosen = AppleFoundationLLMService.generationOptions(for: config).samplingMode
            XCTAssertEqual(chosen, .random(top: 20, seed: 7))
            config.seed = 8
            XCTAssertNotEqual(AppleFoundationLLMService.generationOptions(for: config).samplingMode, chosen)
            config.seed = 7
            config.topK = 21
            XCTAssertNotEqual(AppleFoundationLLMService.generationOptions(for: config).samplingMode, chosen)
        #endif
        config.maxTokens = 0
        XCTAssertNil(AppleFoundationLLMService.generationOptions(for: config).maximumResponseTokens)
    }
}
