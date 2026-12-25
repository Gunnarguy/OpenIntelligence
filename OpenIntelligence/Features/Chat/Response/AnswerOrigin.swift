//
//  AnswerOrigin.swift
//  OpenIntelligence
//

import Foundation

/// How an answer came to be, read from what it recorded. Response Details called a refusal and Quotes only
/// "AI-Generated", and said a refusal came "from general knowledge", though no model wrote either (2026-12-24).
enum AnswerOrigin: Equatable {
    /// The app gave no answer: nothing matched, or what was found didn't hold up.
    case noAnswer
    /// The documents' own words, with no model behind them.
    case quoted
    case model

    static func of(
        _ metadata: ResponseMetadata, structuredAnswer: StructuredAnswer?, hasPassages: Bool
    ) -> AnswerOrigin {
        let decision = metadata.gatingDecision ?? ""
        // The source-only check marks a draft it couldn't back as refused and still shows it, under this warning. The
        // person reads a model's answer there, so it isn't "No Answer Given" (2026-12-24).
        if decision.contains("source_only_abstained"),
            structuredAnswer?.answer.contains(SourceOnlyAnswerService.needsVerificationMark) == true
        {
            return .model
        }
        let isRefusal = ConversationContextRules.isRefusal(
            structuredAnswer: structuredAnswer, gatingDecision: metadata.gatingDecision)
        // `excerpts_only` is Quotes only's answer and the one of excerpts alone when the model can't run.
        let isExcerpts = decision.contains("excerpts_only")
        if structuredAnswer?.refuse == true || metadata.modelUsed == "none" || (isRefusal && (isExcerpts || !hasPassages)) {
            return .noAnswer
        }
        // A value copied from a passage, unless the source-only check then rewrote the sentence around it.
        let isCopiedValue =
            metadata.modelUsed.hasPrefix("Direct Source Extraction") && !decision.contains("source_only_refined")
        if isExcerpts || isCopiedValue || ["Quotes only", "extractive"].contains(metadata.modelUsed) { return .quoted }
        return .model
    }
}
