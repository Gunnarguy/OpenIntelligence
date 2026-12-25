//
//  ConversationMemoryService.swift
//  OpenIntelligence
//
//  Provides persistent conversation memory with intelligent summarization.
//  Enables multi-turn RAG by injecting relevant conversation context into queries.
//
//  Key Features:
//  - Summarizes long conversation history to fit within context window
//  - Extracts key entities and topics mentioned across turns
//  - Provides memory injection for follow-up questions
//  - Maintains per-container conversation context
//
//  Research Basis:
//  - "MemGPT" (Packer et al., 2023): Hierarchical memory for unbounded context
//  - "Conversation Memory" patterns from LangChain/LlamaIndex
//

import Foundation
import NaturalLanguage

#if canImport(FoundationModels)
    import FoundationModels
#endif

// MARK: - Conversation Memory Types

/// A compressed summary of conversation history for context injection
struct ConversationMemory: Codable, Sendable {
    /// Unique identifier for the memory
    let id: UUID

    /// Container this memory belongs to
    let containerId: UUID

    /// Summarized conversation context (compressed)
    var summary: String

    /// Key entities mentioned in the conversation (people, places, concepts)
    var entities: [String]

    /// Recent exchange pairs (last N turns) for immediate context
    var recentTurns: [MemoryTurn]

    /// Topics discussed in this conversation
    var topics: [String]

    /// When this memory was last updated
    var lastUpdated: Date

    /// Number of total turns summarized into this memory
    var totalTurnsSummarized: Int

    /// When the first turn behind the summary and the key topics was added (5.8). Nil in a memory saved before 5.8,
    /// which is read as "unknown": once the library's documents change, that memory's summary and topics are not
    /// given to the model.
    var firstTurnAt: Date?

    init(containerId: UUID) {
        id = UUID()
        self.containerId = containerId
        summary = ""
        entities = []
        recentTurns = []
        topics = []
        lastUpdated = Date()
        totalTurnsSummarized = 0
    }
}

/// A single conversation turn (user query + assistant response) for memory tracking
struct MemoryTurn: Codable, Sendable, Identifiable {
    let id: UUID
    let userQuery: String
    let assistantResponse: String
    let timestamp: Date

    /// Key facts extracted from this turn
    var extractedFacts: [String]

    /// Importance score (0-1) for prioritizing high-value turns during summarization
    /// Higher scores = preserved longer before summarization
    var importanceScore: Float

    /// Whether the answer was a refusal (5.8, `ConversationContextRules.isRefusal`). A refused turn and its question
    /// are kept on record but never given to the model or the query rewriter again: through 5.8's first builds a
    /// refusal from before a re-import kept the next questions refusing until Clear Chat. False in older files.
    var refused: Bool

    init(userQuery: String, assistantResponse: String, timestamp: Date = Date(), refused: Bool = false) {
        id = UUID()
        self.userQuery = userQuery
        self.assistantResponse = assistantResponse
        self.timestamp = timestamp
        extractedFacts = []
        importanceScore = 0.5  // Default mid-importance
        self.refused = refused
    }

    private enum CodingKeys: String, CodingKey {
        case id, userQuery, assistantResponse, timestamp, extractedFacts, importanceScore, refused
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        userQuery = try container.decode(String.self, forKey: .userQuery)
        assistantResponse = try container.decode(String.self, forKey: .assistantResponse)
        timestamp = try container.decode(Date.self, forKey: .timestamp)
        extractedFacts = try container.decode([String].self, forKey: .extractedFacts)
        importanceScore = try container.decode(Float.self, forKey: .importanceScore)
        refused = try container.decodeIfPresent(Bool.self, forKey: .refused) ?? false
    }

    /// Calculate importance based on information density
    mutating func calculateImportance() {
        var score: Float = 0.5

        // Longer, more substantive responses are more important
        let responseWordCount = assistantResponse.split(separator: " ").count
        if responseWordCount > 100 {
            score += 0.15
        } else if responseWordCount > 50 {
            score += 0.1
        } else if responseWordCount < 15 {
            score -= 0.1
        }

        // Turns with extracted facts are more important
        score += Float(min(extractedFacts.count, 5)) * 0.05

        // Questions with specificity indicators are more important
        let specificityIndicators = ["how", "why", "explain", "what is", "difference between", "compare"]
        if specificityIndicators.contains(where: { userQuery.lowercased().contains($0) }) {
            score += 0.1
        }

        // Technical/factual queries are more important to remember
        let technicalIndicators = ["specification", "number", "date", "name", "definition", "formula"]
        if technicalIndicators.contains(where: { userQuery.lowercased().contains($0) }) {
            score += 0.1
        }

        importanceScore = min(1.0, max(0.0, score))
    }
}

// MARK: - What earlier turns may reach a prompt (5.8)

/// Which earlier turns of a conversation may be given to the model and the query rewriter. Two rules, both from a
/// person who re-imported fixed documents and kept getting refusals in the open chat until Clear Chat (2026-11-15):
/// a refused answer never goes back into a prompt, and nothing from before the library's documents last changed does.
nonisolated enum ConversationContextRules {
    /// Whether a question reads and records the library's conversation (its memory and its chat history) (5.9,
    /// 2026-11-23). A scoped ask ("Ask About a Document", a Siri or Shortcuts ask on named documents, `RAGQueryScope`)
    /// answers from those documents alone and offers no follow-up, so it neither reads earlier turns nor leaves one.
    /// Until 5.9 it did both, and an earlier answer about one document overrode the next document's own text: in the
    /// answer test every wrong answer to the middle and end documents' token questions named another document's
    /// token (34 of 34), and 7 had been right until the responsiveness check, given the earlier turns, rewrote them
    /// (`Docs/ai/plans/consistent-answers.md`, "What the wrong answers show").
    static func usesConversation(scope: Set<UUID>?) -> Bool {
        scope?.isEmpty ?? true
    }

    /// Whether a question points back at earlier turns, so that it cannot be read without them (5.9, 2026-11-23):
    /// it opens as a follow-up ("And the deposit?", "What about Project M2?"), names an earlier turn ("you
    /// mentioned", "the other one"), has three words or fewer ("Why?"), or uses a pronoun before naming anything
    /// itself ("When is it due?", "What does that mean?"). A pronoun after a name points inside the question: "Who
    /// owns Project M1 and what is its reporting deadline?" does not point back.
    ///
    /// The answer check reads earlier turns only for such a question. Given them for a question that stands alone,
    /// it judged the facts against them: it called LITM-MIDDLE-42, the one token in the passage it was answered from,
    /// "incorrect ... instead of LITM-BEGINNING-42", an earlier answer's, and the rewrite replaced it
    /// (`BenchmarkRuns/2026-11-22-0231-answer-modes-twice-standard-shipped`, app log lines 12500 and 12546).
    static func pointsBack(_ question: String) -> Bool {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        let words = lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).map(String.init)
        guard !words.isEmpty else { return false }
        if isTooShortToStandAlone(lower, spacedWords: words.count) { return true }
        let leads = ["and ", "also ", "but ", "so ", "then ", "what about", "how about", "what else", "anything else"]
        if leads.contains(where: lower.hasPrefix) || opensAsFollowUpInAnotherLanguage(lower) { return true }
        let references = [
            "you said", "you mention", "you mentioned", "you just", "mentioned earlier", "said earlier",
            "mentioned before",
            "the previous", "previous answer", "your answer", "the last answer", "above", "the same one",
            "the other one",
            "the former", "the latter", "that one", "this one", "the first one", "the second one", "the last one",
        ]
        if references.contains(where: { lower.range(of: "\\b\($0)\\b", options: .regularExpression) != nil }) {
            return true
        }
        let pronouns: Set<String> = [
            "it", "its", "it's", "this", "that", "these", "those", "they", "them", "their", "he", "she", "him", "his",
            "her",
        ]
        // A pronoun counts only before the question names something itself: a capitalised word after the first, or a
        // word with a digit ("M1", "2032").
        let tokens = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).map(String.init)
        for (index, token) in tokens.enumerated() {
            if pronouns.contains(token.lowercased()) { return true }
            let names = index > 0 && (token.first?.isUppercase ?? false) || token.contains(where: \.isNumber)
            if names { return false }
        }
        return false
    }

    /// How a follow-up opens in other languages: "and", "but", "what about", and in Japanese, Chinese and Korean "it",
    /// "this", "that", "he", "she". Read only when Apple's recogniser names the language, since "E", "MA" and "Y" open
    /// English questions too.
    private static let otherLanguagesLeads: [NLLanguage: [String]] = [
        .german: ["und ", "aber ", "was ist mit ", "wie sieht es mit "],
        .french: ["et ", "mais ", "alors ", "qu'en est-il "],
        .spanish: ["y ", "pero ", "entonces ", "qué tal "],
        .italian: ["e ", "ma ", "allora "],
        .portuguese: ["e ", "mas ", "então "],
        .russian: ["а ", "и ", "но "],
        .japanese: ["それ", "その", "これ", "この", "あれ", "あの", "では", "じゃあ", "でも", "また", "他に", "ほかに", "彼"],
        .simplifiedChinese: ["那", "它", "他", "她", "这", "还有", "另外"],
        .traditionalChinese: ["那", "它", "他", "她", "這", "還有", "另外"],
        .korean: ["그리고 ", "그럼 ", "그러면 ", "그것", "이것"],
    ]

    /// Whether a question that is not in English opens as a follow-up (2026-12-24: only English ones were read).
    private static func opensAsFollowUpInAnotherLanguage(_ lowered: String) -> Bool {
        guard let language = NLLanguageRecognizer.dominantLanguage(for: lowered),
            let leads = otherLanguagesLeads[language]
        else { return false }
        let opening = lowered.drop { !$0.isLetter && !$0.isNumber }.replacingOccurrences(of: "\u{2019}", with: "'")
        return leads.contains(where: opening.hasPrefix)
    }

    /// Whether a question is too short to be read alone: three words or fewer. The scripts written without spaces are
    /// counted by Apple's tokenizer, since a whole question was one word there and always pointed back, and get five:
    /// they leave "it" out, so "什么时候能拿回来" ("When can I get it back?") is five words that name nothing (2026-12-24).
    private static func isTooShortToStandAlone(_ lowered: String, spacedWords: Int) -> Bool {
        guard spacedWords <= 3 else { return false }
        let isUnspaced = lowered.unicodeScalars.contains {
            switch $0.value {
            case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF:
                return true
            default: return false
            }
        }
        guard isUnspaced else { return true }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = lowered
        let words = tokenizer.tokens(for: lowered.startIndex..<lowered.endIndex).map { lowered[$0] }
        guard words.count > 3 else { return true }
        // Japanese particles and verb endings are words to the tokenizer ("いつ返ってきますか" is six), and are written in
        // hiragana: only the other words count, unless the question names its topic ("敷金は", "the deposit").
        let isHiragana = { (word: Substring) in
            word.unicodeScalars.allSatisfy { (0x3040...0x309F).contains($0.value) || $0.value == 0x30FC }
        }
        guard words.contains(where: isHiragana) else { return words.count <= 5 }
        if let topic = words.firstIndex(of: "は"), !words[..<topic].allSatisfy(isHiragana) { return false }
        return words.filter { !isHiragana($0) }.count <= 3
    }

    /// Whether a question is searched with what the conversation is about, so that its passages can't be kept for the
    /// same words asked later.
    static func searchNeedsConversation(_ question: String, hasConversation: Bool) -> Bool {
        hasConversation && pointsBack(question)
    }

    /// The gating decisions only a refusal records. "no_documents" is not one: an answer given without passages
    /// records it too. A refusal with that decision is caught by `StructuredAnswer.refuse` instead.
    static let refusalDecisions: Set<String> = [
        "no_sources", "rerank_empty", "low_confidence", "mmr_empty", "high_accuracy_blocked", "context_empty",
        "relevance_gate_failed", "missing_citations", "source_only_abstained",
    ]
    /// A decision that starts with this is a refusal too; the failed gates follow it.
    static let refusalDecisionPrefix = "verification_gates_failed"

    /// The gating token for a refusal that no gate decided (5.8, 2026-11-16), added where the refusal is written:
    /// Quotes only finding no words, the excerpts fallback with no excerpts, Standard's not-found text, a model that
    /// refuses in its own words, a guardrail that cut the answer off, and Deep Think and Maximum's not-found exit and
    /// planner abstention. The badge (`VerificationOutcome`) and the chat read nothing from it, so the answer shows as it
    /// did; only the conversation context leaves it out.
    static let refusedToken = "answer_refused"

    /// Whether an answer was a refusal: its structured answer says so, or its gating decision (a comma-separated
    /// record) holds a decision only a refusal records.
    static func isRefusal(structuredAnswer: StructuredAnswer?, gatingDecision: String?) -> Bool {
        if structuredAnswer?.refuse == true { return true }
        guard let gatingDecision else { return false }
        return gatingDecision.split(separator: ",").contains { token in
            let decision = token.trimmingCharacters(in: .whitespaces)
            return refusalDecisions.contains(decision) || decision.hasPrefix(refusalDecisionPrefix)
                || decision == refusedToken
        }
    }

    /// The gating decision as the chat shows it: without `refusedToken`, and nil when that was all it held, so a
    /// Deep Think or Maximum refusal whose string was empty draws no badge it did not draw before (5.8).
    static func shownGatingDecision(_ gatingDecision: String?) -> String? {
        guard let gatingDecision else { return nil }
        let kept = gatingDecision.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0 != refusedToken }
        return kept.isEmpty ? nil : kept.joined(separator: ",")
    }

    /// `gatingDecision` with `refusedToken` added, once.
    static func markingRefusal(_ gatingDecision: String?) -> String {
        guard let gatingDecision, !gatingDecision.isEmpty else { return refusedToken }
        let tokens = gatingDecision.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return tokens.contains(refusedToken) ? gatingDecision : gatingDecision + "," + refusedToken
    }

    /// A refusal in the first person: the app could not find or answer it.
    static let firstPersonRefusals: [String] = [
        "i couldn't find", "i could not find", "i can't find", "i cannot find", "i was unable to",
        "i wasn't able to", "i was not able to", "i'm unable to", "i am unable to", "i can't answer",
        "i cannot answer", "i can't determine", "i cannot determine", "i don't have enough", "i do not have enough",
        "i found no", "i didn't find", "i did not find", "insufficient evidence",
    ]
    /// Words that make a sentence about the documents as a whole, not about something in them ("the lease", "the
    /// policy"): "Your documents do not say ..." is a refusal, "The lease does not mention pets." is an answer.
    static let documentSubjects: [String] = [
        "your documents", "the documents", "these documents", "the provided", "provided documents", "the passages",
        "these passages", "the sources", "the excerpts", "your library", "your files", "the text provided",
    ]
    /// What a sentence about the documents says when they hold nothing on the question.
    static let absenceWords: [String] = [
        "do not", "don't", "does not", "doesn't", "no information", "nothing about", "no mention", "no details",
        "not mention", "not contain", "not include", "not say", "not specify", "not provide", "not cover",
    ]
    /// The same three lists in other languages (2026-12-24: a refusal in German went back into the next prompt as an
    /// answer): "I couldn't find it", the documents as a whole, and what is said of them when they hold nothing.
    private static let otherLanguagesRefusals: [(firstPerson: [String], subjects: [String], absence: [String])] = [
        (  // German
            ["ich konnte keine", "ich konnte nichts", "ich konnte dazu", "ich kann diese frage nicht", "ich finde keine",
             "ich habe keine", "ich habe nichts"],
            ["die dokumente", "den dokumenten", "ihre dokumente", "ihren dokumenten", "diese dokumente", "diesen dokumenten",
             "bereitgestellten", "die auszüge", "den auszügen", "die quellen", "den quellen"],
            ["enthalten keine", "enthalten nichts", "keine information", "keine angabe", "keine hinweise", "steht nichts",
             "dazu nichts", "nichts dazu", "nichts darüber", "nichts über", "nicht erwähnt", "erwähnen kein",
             "nicht angegeben", "nicht enthalten", "geht nicht hervor"]
        ),
        (  // French
            ["je n'ai pas trouvé", "je n'ai trouvé aucun", "je n'ai rien trouvé", "je n'ai pas pu trouver",
             "je ne trouve", "je ne peux pas répondre", "je ne suis pas en mesure de"],
            ["vos documents", "les documents", "ces documents", "documents fournis", "les extraits", "les passages",
             "les sources"],
            ["ne contiennent pas", "ne contiennent aucun", "ne mentionnent pas", "ne mentionnent aucun", "ne précisent pas",
             "n'indiquent pas", "ne disent pas", "ne disent rien", "ne fournissent pas", "ne fournissent aucun",
             "aucune information", "aucune mention"]
        ),
        (  // Spanish
            ["no encontré", "no he encontrado", "no encuentro", "no pude encontrar", "no he podido encontrar",
             "no puedo encontrar", "no puedo responder"],
            ["tus documentos", "sus documentos", "los documentos", "estos documentos", "documentos proporcionados",
             "los fragmentos", "los pasajes", "los extractos", "las fuentes"],
            ["no contienen", "no mencionan", "no incluyen", "no especifican", "no indican", "no dicen", "no proporcionan",
             "no hay información", "no hay ninguna", "no se menciona", "ninguna información", "ninguna mención"]
        ),
        (  // Italian
            ["non ho trovato", "non trovo", "non riesco a trovare", "non sono riuscito a", "non posso rispondere"],
            ["i tuoi documenti", "nei tuoi documenti", "i documenti", "nei documenti", "questi documenti",
             "documenti forniti", "gli estratti", "i passaggi", "le fonti"],
            ["non contengono", "non menzionano", "non includono", "non specificano", "non indicano", "non dicono",
             "non forniscono", "non ci sono informazioni", "nessuna informazione", "non viene menzionat"]
        ),
        (  // Portuguese
            ["não encontrei", "não consegui encontrar", "não consigo encontrar", "não foi possível encontrar",
             "não posso responder"],
            ["seus documentos", "os documentos", "nos documentos", "estes documentos", "esses documentos",
             "documentos fornecidos", "os trechos", "as fontes"],
            ["não contêm", "não mencionam", "não incluem", "não especificam", "não indicam", "não dizem", "não fornecem",
             "não há informaç", "não há nenhuma", "nenhuma informação", "nenhuma menção"]
        ),
        (  // Japanese
            ["見つけることができませんでした", "お答えできません", "回答できません", "答えられません"],
            ["提供されたドキュメント", "提供された文書", "提供された書類", "提供された資料", "提供された抜粋", "提供された情報",
             "これらのドキュメント", "これらの文書", "これらの書類", "これらの資料", "情報はドキュメントに", "情報は文書に",
             "情報は資料に"],
            ["記載がありません", "記載はありません", "記載されていません", "含まれていません", "情報がありません", "情報はありません",
             "言及されていません", "言及がありません", "情報は見つかりません", "情報が見つかりません", "記載は見つかりません",
             "記載が見つかりません", "書かれていません"]
        ),
        (  // Chinese
            ["我找不到", "我没有找到", "我沒有找到", "我未能找到", "我无法找到", "我無法找到", "无法回答", "無法回答"],
            ["提供的文", "提供的资料", "提供的資料", "这些文档", "这些文件", "這些文檔", "這些文件", "您的文", "你的文"],
            ["没有提到", "沒有提到", "没有提及", "沒有提及", "未提及", "未提到", "没有包含", "沒有包含", "没有找到相关",
             "沒有找到相關", "没有找到关于", "沒有找到關於", "没有相关", "沒有相關", "没有关于", "沒有關於", "没有说明", "沒有說明", "未说明", "未說明"]
        ),
        (  // Korean
            ["답변할 수 없습니다", "답변드릴 수 없습니다", "답할 수 없습니다"],
            ["제공된 문서", "제공된 자료", "제공된 발췌", "제공하신 문서", "제공하신 자료", "이 문서들",
             "정보는 문서에", "정보가 문서에", "내용은 문서에", "내용이 문서에"],
            ["언급되어 있지 않습니다", "언급이 없습니다", "포함되어 있지 않습니다", "정보가 없습니다", "나와 있지 않습니다",
             "정보를 찾을 수 없습니다", "정보를 찾지 못했습니다", "내용을 찾을 수 없습니다", "내용을 찾지 못했습니다"]
        ),
    ]
    /// "The documents" in Japanese, Chinese and Korean, which have no "the": all of them only where a clause opens with
    /// it. After another word it is one kind of paper: "必要書類に印鑑証明書は含まれていません" ("The required papers do not
    /// include a seal certificate") is an answer (2026-12-24).
    private static let openingDocumentSubjects = [
        "ドキュメントに", "ドキュメント内", "ドキュメントの中", "文書に", "文書内", "文書の中", "資料に", "資料内", "資料の中", "抜粋に",
        "文档中", "文檔中", "文件中", "资料中", "資料中", "在文档中", "在文檔中", "在文件中", "在资料中", "在資料中",
        "문서에", "문서들에", "자료에", "발췌문에",
    ]
    /// "Yes" and "no" in those languages: what follows is a finding, as after "No,".
    private static let otherLanguagesYesAndNo = [
        "ja,", "nein", "oui", "non,", "sí", "sì", "no:", "sim,", "não,", "はい", "いいえ", "是的", "不,", "不，", "네,", "아니",
    ]
    /// The longest answer read as a refusal in its own words. The refusals seen run one to three sentences, about 60
    /// to 300 characters; a longer uncited answer that opens with a gap usually goes on to answer.
    static let ownWordsRefusalLimit = 500

    /// Whether the model refused in its own words (5.8, 2026-11-16): an answer of at most `ownWordsRefusalLimit`
    /// characters that cites no passage and whose first sentence (to the first `.`, `!`, `?`, `;` or line break)
    /// either says in the first person that it could not find or answer it, or says of the documents as a whole that
    /// they hold nothing on it. An answer citing a passage is never one, and neither is one opening "No," or "Yes,": a
    /// negative finding ("No, the contract does not contain a non-compete clause.") is an answer, and is usually
    /// uncited because citations skip negative sentences.
    static func refusesInItsOwnWords(_ answer: String) -> Bool {
        let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= ownWordsRefusalLimit else { return false }
        guard text.range(of: #"\[S\d"#, options: .regularExpression) == nil else { return false }
        let lowered = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        guard !lowered.hasPrefix("no,"), !lowered.hasPrefix("no."), !lowered.hasPrefix("yes") else { return false }
        let end = lowered.firstIndex { ".!?;\n。！？；".contains($0) } ?? lowered.endIndex
        let firstSentence = lowered[..<end]
        if firstPersonRefusals.contains(where: { firstSentence.contains($0) }) { return true }
        if documentSubjects.contains(where: { firstSentence.contains($0) }),
            absenceWords.contains(where: { firstSentence.contains($0) })
        {
            return true
        }
        guard !otherLanguagesYesAndNo.contains(where: { lowered.hasPrefix($0) }) else { return false }
        let opensWithDocuments = firstSentence.split(whereSeparator: { "、，,：:".contains($0) }).contains { clause in
            let opening = clause.drop(while: \.isWhitespace)
            return openingDocumentSubjects.contains { opening.hasPrefix($0) }
        }
        return otherLanguagesRefusals.contains { language in
            language.firstPerson.contains { firstSentence.contains($0) }
                || (opensWithDocuments || language.subjects.contains { firstSentence.contains($0) })
                    && language.absence.contains { firstSentence.contains($0) }
        }
    }

    /// The question and answer a new conversation starts with when Siri hands its answer to the chat (Ask a Follow-up,
    /// `AppDestination.continueAnswer`).
    @MainActor static func handOffMessages(question: String, answer: String, at time: Date = Date()) -> [ChatMessage] {
        [
            ChatMessage(role: .user, content: question, timestamp: time),
            // A refusal Siri gave is left out like any other (5.8): not marked as handed off, it reads as a message
            // with no answer behind it.
            ChatMessage(
                role: .assistant, content: answer, timestamp: time, handedOff: !refusesInItsOwnWords(answer)),
        ]
    }

    /// An assistant message the app wrote for a failure (an error, or an answer cut off), which has neither the
    /// answer's metadata nor a structured answer. Not Siri's hand-off answer, which has neither either (5.8,
    /// `ChatMessage.handedOff`): with conversation memory off it was left out of the next question's history.
    @MainActor static func isErrorMessage(_ message: ChatMessage) -> Bool {
        message.role == .assistant && message.metadata == nil && message.structuredAnswer == nil
            && !message.handedOff
    }

    /// Whether a memory turn may be given to the model: not refused, and not older than the library's last change
    /// of documents.
    @MainActor static func isUsable(_ turn: MemoryTurn, documentsChangedAt: Date?) -> Bool {
        guard !turn.refused else { return false }
        guard let documentsChangedAt else { return true }
        return turn.timestamp >= documentsChangedAt
    }

    /// Whether a memory's summary and key topics may be given to the model: they come from turns since
    /// `firstTurnAt`, so not once the documents changed after that (or when it is unknown).
    @MainActor static func summaryIsUsable(_ memory: ConversationMemory, documentsChangedAt: Date?) -> Bool {
        guard let documentsChangedAt else { return true }
        guard let firstTurnAt = memory.firstTurnAt else { return false }
        return firstTurnAt >= documentsChangedAt
    }

    /// The earlier messages of a chat that may be given to the model, oldest first: no system messages, none from
    /// before the library's documents last changed, and no refused or failed answer, together with the question
    /// it answered.
    @MainActor static func usableEarlierMessages(_ messages: [ChatMessage], documentsChangedAt: Date?) -> [ChatMessage]
    {
        let conversation = messages.filter { $0.role != .system }
        var dropped = Set<Int>()
        for (index, message) in conversation.enumerated() {
            let asked = index > 0 && conversation[index - 1].role == .user ? index - 1 : nil
            // An answer goes with its question: one asked before the change goes, even if answered after it.
            if let documentsChangedAt {
                let questionBefore =
                    message.role == .assistant && asked.map { conversation[$0].timestamp < documentsChangedAt } == true
                if message.timestamp < documentsChangedAt || questionBefore {
                    dropped.insert(index)
                    continue
                }
            }
            guard message.role == .assistant else { continue }
            let refused =
                isErrorMessage(message)
                || isRefusal(
                    structuredAnswer: message.structuredAnswer, gatingDecision: message.metadata?.gatingDecision)
            guard refused else { continue }
            dropped.insert(index)
            if let asked { dropped.insert(asked) }
        }
        return conversation.enumerated().filter { !dropped.contains($0.offset) }.map(\.element)
    }
}

/// When each library's set of documents last changed (5.8), kept in this device's defaults so it survives a relaunch.
/// A change is a document added to or gone from the library, or a document whose passage count changed; a document's
/// summary passage or its content tags are not. Earlier conversation turns are not given to the model once the
/// documents they were answered from changed (`ConversationContextRules`).
@MainActor
final class LibraryDocumentChanges {
    static let shared = LibraryDocumentChanges(defaults: .standard)

    static let tokensKey = "libraryDocumentTokens"
    static let changedAtKey = "libraryDocumentsChangedAt"
    static let seededKey = "libraryDocumentTokensSeeded"

    private let defaults: UserDefaults
    private var tokens: [String: String]
    private var changedAt: [String: Double]
    /// Whether a first look has been recorded. After it, a library seen for the first time (one that had no
    /// documents, given its first) is a change.
    private var seeded: Bool

    init(defaults: UserDefaults) {
        self.defaults = defaults
        tokens = defaults.dictionary(forKey: Self.tokensKey) as? [String: String] ?? [:]
        changedAt = defaults.dictionary(forKey: Self.changedAtKey) as? [String: Double] ?? [:]
        seeded = defaults.bool(forKey: Self.seededKey)
    }

    /// When the library's documents last changed, or nil if no change has been seen since 5.8.
    func changedAt(_ libraryId: UUID) -> Date? {
        changedAt[libraryId.uuidString].map { Date(timeIntervalSince1970: $0) }
    }

    /// Compares each library's documents (id and passage count) with what was last recorded, and records `now` for
    /// each library whose set differs. The first look records no change, so the first launch of 5.8 ends no
    /// conversation; after it, a library given its first documents is a change, and so is one left with none.
    @discardableResult
    func record(_ documents: [(id: UUID, library: UUID, passages: Int)], now: Date = Date()) -> [UUID] {
        var byLibrary: [String: [(id: UUID, passages: Int)]] = [:]
        for document in documents {
            byLibrary[document.library.uuidString, default: []].append((id: document.id, passages: document.passages))
        }
        var current: [String: String] = [:]
        for (library, documents) in byLibrary {
            current[library] = RAGService.queryCacheDocumentsToken(documents, appVersion: "")
        }
        let emptyToken = RAGService.queryCacheDocumentsToken([], appVersion: "")
        var changed: [UUID] = []
        for library in Set(current.keys).union(tokens.keys) {
            let new = current[library] ?? emptyToken
            guard let old = tokens[library] ?? (seeded ? emptyToken : nil) else { continue }
            if old != new, let id = UUID(uuidString: library) {
                changedAt[library] = now.timeIntervalSince1970
                changed.append(id)
            }
        }
        var next = tokens
        for (library, token) in current { next[library] = token }
        for library in tokens.keys where current[library] == nil { next[library] = emptyToken }
        if !seeded {
            seeded = true
            defaults.set(true, forKey: Self.seededKey)
        }
        guard next != tokens || !changed.isEmpty else { return [] }
        tokens = next
        defaults.set(tokens, forKey: Self.tokensKey)
        if !changed.isEmpty {
            defaults.set(changedAt, forKey: Self.changedAtKey)
        }
        return changed
    }
}

/// Configuration for conversation memory behavior
struct ConversationMemoryConfig: Sendable {
    /// Maximum recent turns to keep verbatim (not summarized)
    let maxRecentTurns: Int

    /// Maximum characters for the memory summary
    let maxSummaryLength: Int

    /// Minimum turns before triggering summarization
    let summarizationThreshold: Int

    /// Maximum entities to track
    let maxEntities: Int

    /// Maximum topics to track
    let maxTopics: Int

    static let `default` = ConversationMemoryConfig(
        maxRecentTurns: 3,
        maxSummaryLength: 1000,
        summarizationThreshold: 5,
        maxEntities: 20,
        maxTopics: 10
    )

    static let compact = ConversationMemoryConfig(
        maxRecentTurns: 2,
        maxSummaryLength: 500,
        summarizationThreshold: 3,
        maxEntities: 10,
        maxTopics: 5
    )
}

// MARK: - Conversation Memory Service

/// Service for managing conversation memory with intelligent summarization.
///
/// Provides:
/// 1. **Incremental Summarization**: Compresses old turns into a running summary
/// 2. **Entity Tracking**: Maintains list of key entities across the conversation
/// 3. **Context Injection**: Formats memory for inclusion in RAG prompts
/// 4. **Persistence**: Saves/loads memory to disk per container
/// 5. **Semantic Relevance Scoring**: Prioritizes memory most relevant to current query
/// 6. **Query-Adaptive Budgeting**: Scales memory injection based on query complexity
///
/// Performance Optimizations:
/// - Debounced disk writes (2 second delay) to prevent thrashing
/// - Non-blocking summarization (runs in background)
/// - Token-aware context injection to respect 4K limit
/// - Semantic filtering to maximize signal-to-noise ratio
@available(iOS 26.0, *)
@MainActor
final class ConversationMemoryService {
    // MARK: - Singleton

    static let shared = ConversationMemoryService()
    private init() {}

    // MARK: - In-Memory Cache

    /// Per-container memory cache
    private var memoryCache: [UUID: ConversationMemory] = [:]

    // MARK: - Debounced Persistence

    /// Containers with pending saves (debounced to prevent disk thrashing)
    private var pendingSaves: Set<UUID> = []
    private var saveTask: Task<Void, Never>?
    private let saveDebounceDuration: TimeInterval = 2.0

    /// Every write of a memory file goes through this one queue, in order, so the empty memory a clear writes is
    /// never overtaken by an older write still on its way (5.8).
    private nonisolated static let writeQueue = DispatchQueue(label: "ConversationMemoryService.write", qos: .utility)

    /// Counts the clears of each library's memory (5.8). A background summary started before a clear finds the count
    /// moved and is dropped instead of writing the cleared conversation back.
    private(set) var clearCounts: [UUID: Int] = [:]

    /// `clearCounts` as they were when the question being answered was asked (5.9.1), set by `RAGService.query`. A turn is
    /// added after its answer, so through 5.9 a new conversation started before then, in another window or right after
    /// the answer, began with a turn of the one before it (measured 2026-12-24).
    @TaskLocal static var clearCountsWhenAsked: [UUID: Int]?

    /// Libraries deleted since launch (5.8, `removeMemory`): nothing is saved for them again.
    private var removedLibraries: Set<UUID> = []

    /// When each memory file was last changed, as of the read or write its copy in memory matches, and the writes still
    /// on their way. A file with another date came from another device, so it is read again (2026-12-24: a
    /// conversation cleared on the iPhone came back from a Mac that had been open since before).
    private var knownFileDates: [UUID: Date] = [:]
    private var writesOnTheirWay: [UUID: Int] = [:]

    // MARK: - Adaptive Token Budget

    /// Base character budget for memory context
    private let baseMemoryBudget: Int = 2000

    /// Minimum budget (for simple queries)
    private let minMemoryBudget: Int = 500

    /// Maximum budget (for complex multi-part queries)
    private let maxMemoryBudget: Int = 3000

    /// Calculate adaptive budget based on query complexity
    private func adaptiveBudget(for query: String) -> Int {
        let wordCount = query.split(separator: " ").count
        let hasPronouns =
            query.range(of: "\\b(it|this|that|they|them|those|these|he|she|his|her)\\b", options: .regularExpression)
            != nil
        let hasFollowUp =
            query.lowercased().hasPrefix("and ") || query.lowercased().hasPrefix("also ")
            || query.lowercased().hasPrefix("what about")
        let hasReference =
            query.contains("mentioned") || query.contains("earlier") || query.contains("before")
            || query.contains("previous")

        var budget = baseMemoryBudget

        // Simple short queries need less memory context
        if wordCount < 5 && !hasPronouns && !hasFollowUp {
            budget = minMemoryBudget
        }
        // Queries with references to prior conversation need more
        else if hasReference || hasFollowUp {
            budget = maxMemoryBudget
        }
        // Queries with pronouns need moderate context for resolution
        else if hasPronouns {
            budget = baseMemoryBudget + 500
        }

        return budget
    }

    // MARK: - Configuration

    private var config: ConversationMemoryConfig = .default

    func configure(with config: ConversationMemoryConfig) {
        self.config = config
    }

    // MARK: - Memory Management

    /// Get or create memory for a container
    func memory(for containerId: UUID) -> ConversationMemory {
        if let cached = memoryCache[containerId] {
            guard fileChangedElsewhere(for: containerId), let loaded = loadMemory(for: containerId) else { return cached }
            memoryCache[containerId] = loaded
            return loaded
        }

        // Try loading from disk
        if let loaded = loadMemory(for: containerId) {
            memoryCache[containerId] = loaded
            return loaded
        }

        // Create new memory
        let newMemory = ConversationMemory(containerId: containerId)
        memoryCache[containerId] = newMemory
        return newMemory
    }

    /// Whether the memory's file is not the one its copy in memory was read from or written to. Never while a save
    /// of our own is waiting or being written: that one is newer.
    private func fileChangedElsewhere(for containerId: UUID) -> Bool {
        guard !pendingSaves.contains(containerId), writesOnTheirWay[containerId, default: 0] == 0,
            let date = Self.modificationDate(of: memoryURL(for: containerId))
        else { return false }
        return date != knownFileDates[containerId]
    }

    private nonisolated static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// Add a new conversation turn and update memory
    ///
    /// Optimized for non-blocking operation:
    /// - Synchronous updates to in-memory cache (fast)
    /// - Debounced disk writes (prevents thrashing)
    /// - Background summarization (doesn't block caller)
    /// - Importance scoring for intelligent summarization prioritization
    /// `refused` (5.8): the answer was a refusal (`ConversationContextRules.isRefusal`). The turn is kept on record and
    /// adds nothing to the key topics; it is never given to the model again.
    /// `clearCount` (5.9.1): how many times the library had been cleared when the question was asked. A turn from before a
    /// clear is left out.
    func addTurn(
        userQuery: String,
        assistantResponse: String,
        refused: Bool = false,
        for containerId: UUID,
        clearCount: Int? = nil
    ) async {
        // A turn still on its way for a deleted library would write its file back (5.8, `removeMemory`).
        guard !removedLibraries.contains(containerId) else { return }
        if let clearCount, clearCount != clearCounts[containerId, default: 0] { return }
        var memory = memory(for: containerId)

        // Create the new turn
        var turn = MemoryTurn(userQuery: userQuery, assistantResponse: assistantResponse, refused: refused)

        if !refused {
            // Extract facts from the response (simple extraction - fast, no LLM)
            turn.extractedFacts = extractFacts(from: assistantResponse)
        }

        // DYNAMIC: Calculate importance score for prioritized summarization
        turn.calculateImportance()

        // Add to recent turns
        memory.recentTurns.append(turn)
        if memory.firstTurnAt == nil {
            // A memory saved before 5.8 already holds turns, a summary or topics of unknown age: its start is
            // unknown, so it never counts as begun after a change of documents.
            let heldEarlierTurns =
                memory.recentTurns.count > 1 || !memory.summary.isEmpty || !memory.entities.isEmpty
                || !memory.topics.isEmpty
            memory.firstTurnAt = heldEarlierTurns ? .distantPast : turn.timestamp
        }

        if !refused {
            // Extract and track entities from the query and response (fast regex, no LLM)
            let newEntities = extractEntities(from: userQuery + " " + assistantResponse)
            memory.entities = Array(Set(memory.entities + newEntities).prefix(config.maxEntities))

            // Extract topics (fast, no LLM)
            let newTopics = extractTopics(from: userQuery)
            memory.topics = Array(Set(memory.topics + newTopics).prefix(config.maxTopics))
        }

        // Update timestamp
        memory.lastUpdated = Date()

        // Update cache immediately (fast)
        memoryCache[containerId] = memory

        // Schedule debounced disk save (non-blocking)
        scheduleDebouncedSave(for: containerId)

        // Check if we need to summarize older turns (background, non-blocking)
        if memory.recentTurns.count > config.maxRecentTurns + config.summarizationThreshold {
            let memorySnapshot = memory
            let clearCount = clearCounts[containerId, default: 0]
            Task.detached(priority: .utility) { [weak self] in
                await self?.performBackgroundSummarization(for: memorySnapshot, clearCount: clearCount)
            }
        }

        Log.debug(
            "[ConversationMemory] Added turn. Recent: \(memory.recentTurns.count), Entities: \(memory.entities.count)",
            category: .retrieval)
    }

    // MARK: - Semantic Relevance Scoring

    /// Score how relevant a memory turn is to the current query
    /// Uses keyword overlap and entity matching (fast, no LLM needed)
    private func relevanceScore(turn: MemoryTurn, to query: String) -> Float {
        let queryWords = Set(query.lowercased().split(separator: " ").map(String.init))
        let turnWords = Set(
            (turn.userQuery + " " + turn.assistantResponse).lowercased().split(separator: " ").map(String.init))

        // Jaccard similarity for keyword overlap
        let intersection = queryWords.intersection(turnWords)
        let union = queryWords.union(turnWords)
        let jaccard = union.isEmpty ? 0 : Float(intersection.count) / Float(union.count)

        // Boost for entity matches
        let queryEntities = extractEntities(from: query)
        let turnEntities = extractEntities(from: turn.userQuery + " " + turn.assistantResponse)
        let entityOverlap = Float(Set(queryEntities).intersection(Set(turnEntities)).count)

        // Boost for fact relevance
        let factBoost: Float =
            turn.extractedFacts.contains { fact in
                queryWords.contains { word in fact.lowercased().contains(word) }
            } ? 0.2 : 0

        // Recency boost (more recent = higher score)
        let age = Date().timeIntervalSince(turn.timestamp)
        let recencyBoost = max(0, Float(1.0 - age / 3600)) * 0.1  // Decay over 1 hour

        return jaccard + (entityOverlap * 0.15) + factBoost + recencyBoost
    }

    /// Rank turns by relevance to query and return top-k
    private func rankTurnsByRelevance(_ turns: [MemoryTurn], to query: String, topK: Int) -> [MemoryTurn] {
        let scored = turns.map { (turn: $0, score: relevanceScore(turn: $0, to: query)) }
        let sorted = scored.sorted { $0.score > $1.score }
        return Array(sorted.prefix(topK).map { $0.turn })
    }

    /// Generate context injection string for RAG prompts
    ///
    /// **Dynamic Optimizations:**
    /// - Query-adaptive token budget (simple queries get less, follow-ups get more)
    /// - Semantic relevance scoring (prioritizes memory relevant to current query)
    /// - Prioritizes recent turns over summary, and summary over entities
    ///
    /// Refused turns, and turns from before `documentsChangedAt` (the library's last change of documents), are left
    /// out; so are the summary and key topics when they may hold such turns (5.8, `ConversationContextRules`).
    func contextInjection(for containerId: UUID, query: String = "", documentsChangedAt: Date? = nil) -> String {
        var memory = memory(for: containerId)
        memory.recentTurns = memory.recentTurns.filter {
            ConversationContextRules.isUsable($0, documentsChangedAt: documentsChangedAt)
        }
        if !ConversationContextRules.summaryIsUsable(memory, documentsChangedAt: documentsChangedAt) {
            memory.summary = ""
            memory.entities = []
        }

        guard !memory.summary.isEmpty || !memory.recentTurns.isEmpty else {
            return ""
        }

        // DYNAMIC: Adaptive budget based on query characteristics
        let budget = query.isEmpty ? baseMemoryBudget : adaptiveBudget(for: query)

        var context = "## Conversation Context\n\n"
        var remainingBudget = budget - context.count

        // PRIORITY 1: Recent turns (ranked by relevance if query provided)
        if !memory.recentTurns.isEmpty && remainingBudget > 200 {
            var recentSection = "### Recent Conversation\n"

            // DYNAMIC: Rank by relevance if query provided, otherwise by recency. The newest turn always comes first,
            // so that it has room, and the turns are printed oldest first (2026-12-24: a short follow-up could miss the
            // turn it pointed at).
            var turnsToShow = Array(memory.recentTurns.suffix(1))
            let earlierTurns = Array(memory.recentTurns.dropLast())
            if !query.isEmpty && memory.recentTurns.count > 2 {
                turnsToShow += rankTurnsByRelevance(earlierTurns, to: query, topK: config.maxRecentTurns - 1)
            } else {
                turnsToShow += earlierTurns.suffix(config.maxRecentTurns - 1).reversed()
            }

            var shown: [UUID: String] = [:]
            var used = recentSection.count
            for turn in turnsToShow {
                let turnText = "User (\(shown.count + 1)): \(turn.userQuery)\n"
                // Dynamically truncate based on remaining budget
                let maxResponseLen = min(300, max(100, remainingBudget - turnText.count - 50))
                let truncatedResponse = String(turn.assistantResponse.prefix(maxResponseLen))
                let suffix = turn.assistantResponse.count > maxResponseLen ? "..." : ""
                let fullTurn = turnText + "Assistant: \(truncatedResponse)\(suffix)\n\n"

                if used + fullTurn.count < remainingBudget {
                    shown[turn.id] = "\(turn.userQuery)\nAssistant: \(truncatedResponse)\(suffix)\n\n"
                    used += fullTurn.count
                }
            }
            for (index, text) in memory.recentTurns.compactMap({ shown[$0.id] }).enumerated() {
                recentSection += "User (\(index + 1)): \(text)"
            }

            context += recentSection
            remainingBudget -= recentSection.count
        }

        // PRIORITY 2: Summary (provides broader context if budget allows)
        if !memory.summary.isEmpty && remainingBudget > 150 {
            let summaryHeader = "### Previous Discussion Summary\n"
            let availableForSummary = remainingBudget - summaryHeader.count - 50
            let truncatedSummary = String(memory.summary.prefix(availableForSummary))
            let summarySection = summaryHeader + truncatedSummary + "\n\n"

            context += summarySection
            remainingBudget -= summarySection.count
        }

        // PRIORITY 3: Key entities (filter to query-relevant if possible)
        if !memory.entities.isEmpty && remainingBudget > 100 {
            let entitiesHeader = "### Key Topics: "

            // DYNAMIC: Prioritize entities that appear in query
            let relevantEntities: [String]
            if !query.isEmpty {
                let queryLower = query.lowercased()
                let (matching, other) = memory.entities.reduce(into: ([String](), [String]())) { result, entity in
                    if queryLower.contains(entity.lowercased()) {
                        result.0.append(entity)
                    } else {
                        result.1.append(entity)
                    }
                }
                relevantEntities = Array((matching + other).prefix(5))
            } else {
                relevantEntities = Array(memory.entities.prefix(5))
            }

            let entitiesSection = entitiesHeader + relevantEntities.joined(separator: ", ") + "\n\n"

            if entitiesSection.count < remainingBudget {
                context += entitiesSection
            }
        }

        Log.debug(
            "[ConversationMemory] Context injection: \(context.count) chars (budget: \(budget), query-aware: \(!query.isEmpty))",
            category: .retrieval)
        return context
    }

    /// Generate a concise context string for pronoun resolution
    func pronounResolutionContext(for containerId: UUID) -> String {
        let memory = memory(for: containerId)

        guard let lastTurn = memory.recentTurns.last else {
            return ""
        }

        // For pronoun resolution, we mainly need the last Q&A pair
        var context = "Previous question: \(lastTurn.userQuery)\n"

        // Include key facts from the answer
        if !lastTurn.extractedFacts.isEmpty {
            context += "Key information: \(lastTurn.extractedFacts.joined(separator: "; "))\n"
        }

        // Include tracked entities
        if !memory.entities.isEmpty {
            context += "Mentioned topics: \(memory.entities.prefix(5).joined(separator: ", "))\n"
        }

        return context
    }

    /// Clear memory for a container
    ///
    /// Saves an empty memory instead of deleting the file (5.8): with iCloud on, the library's shared copy is merged
    /// newest-file-wins, so a deleted local file was copied back from the shared one and the cleared conversation
    /// returned. A save still waiting for its debounce is dropped, and a summary still being written is discarded.
    func clearMemory(for containerId: UUID) {
        clearCounts[containerId, default: 0] += 1
        pendingSaves.remove(containerId)
        let empty = ConversationMemory(containerId: containerId)
        memoryCache[containerId] = empty
        saveMemory(empty)
        Log.debug("[ConversationMemory] Cleared memory for container \(containerId)", category: .retrieval)
    }

    /// Removes a deleted library's memory and its file (5.8, 2026-11-16). Through 5.8's first builds a deleted
    /// library's conversation memory stayed on the device, holding its questions and answers. Its iCloud copy goes with
    /// the shared library: the sync pass removes what the deleted-libraries record names (`WorkspaceSyncService+Deletions`)
    /// and nothing for being absent from a list. A save waiting for its debounce is dropped, a summary still being written is discarded, nothing
    /// is saved for the library again, and the removal is queued behind every write already queued, so none of them
    /// writes the file back.
    func removeMemory(for containerId: UUID) {
        clearCounts[containerId, default: 0] += 1
        pendingSaves.remove(containerId)
        memoryCache.removeValue(forKey: containerId)
        removedLibraries.insert(containerId)
        let url = memoryURL(for: containerId)
        Self.writeQueue.async {
            try? WorkspaceSyncService.coordinatedRemoveItem(at: url)
        }
        Log.debug("[ConversationMemory] Removed memory of deleted container \(containerId)", category: .retrieval)
    }

    /// Waits until every memory file write queued so far is on disk. For tests.
    nonisolated static func waitForWrites() {
        writeQueue.sync {}
    }

    /// Forgets the in-memory copies so the next read comes from disk. For tests.
    func dropCachedMemories() {
        memoryCache.removeAll()
    }

    /// Writes any save waiting for its debounce now. For tests.
    func flushPendingSavesNow() {
        saveTask?.cancel()
        flushPendingSaves()
    }

    // MARK: - Debounced Persistence

    /// Schedule a debounced save operation to prevent disk thrashing
    private func scheduleDebouncedSave(for containerId: UUID) {
        pendingSaves.insert(containerId)

        // Cancel existing task if any
        saveTask?.cancel()

        // Schedule new debounced save
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))

            guard !Task.isCancelled else { return }

            await MainActor.run {
                self?.flushPendingSaves()
            }
        }
    }

    /// Flush all pending saves to disk
    private func flushPendingSaves() {
        let containersToSave = pendingSaves
        pendingSaves.removeAll()

        for containerId in containersToSave {
            if let memory = memoryCache[containerId] {
                saveMemory(memory)
            }
        }

        if !containersToSave.isEmpty {
            Log.debug(
                "[ConversationMemory] Flushed \(containersToSave.count) pending saves to disk", category: .retrieval)
        }
    }

    /// Perform background summarization without blocking the caller
    ///
    /// DYNAMIC: Uses importance scoring to preserve high-value turns longer.
    /// Low-importance turns are summarized first, high-importance turns are kept verbatim.
    private func performBackgroundSummarization(for memory: ConversationMemory, clearCount: Int) async {
        // DYNAMIC: Sort turns by importance - summarize LOW importance first
        // Keep high-importance turns in recentTurns longer
        let sortedByImportance = memory.recentTurns.sorted { $0.importanceScore < $1.importanceScore }

        // Calculate how many to summarize (keep maxRecentTurns, but prioritize high importance)
        let countToSummarize = max(0, sortedByImportance.count - config.maxRecentTurns)
        guard countToSummarize > 0 else { return }

        // Take the LOWEST importance turns for summarization
        let turnsToSummarize = Array(sortedByImportance.prefix(countToSummarize))

        // Build text to summarize
        var textToSummarize = ""
        if !memory.summary.isEmpty {
            textToSummarize += "Previous summary: \(memory.summary)\n\nNew conversation:\n"
        }

        // A refused turn is never given to the model again, a summary included (5.8).
        for turn in turnsToSummarize where !turn.refused {
            // Include importance in summary for context
            let importanceLabel = turn.importanceScore > 0.7 ? "[Important] " : ""
            textToSummarize +=
                "\(importanceLabel)Q: \(turn.userQuery)\nA: \(String(turn.assistantResponse.prefix(500)))\n\n"
        }

        // Generate summary using LLM (this is the slow part). Turns that were all refused leave the summary as it was.
        let newSummary: String
        if turnsToSummarize.contains(where: { !$0.refused }) {
            newSummary = await generateSummary(for: textToSummarize)
        } else {
            newSummary = memory.summary
        }

        // The memory was cleared while the summary was written (5.8): writing it back would restore the conversation.
        guard clearCounts[memory.containerId, default: 0] == clearCount else {
            Log.debug("[ConversationMemory] Dropped a summary of a cleared memory", category: .retrieval)
            return
        }

        // Update memory atomically: the memory as it is now, not as it was before the model call.
        guard
            let updated = Self.applying(
                summary: String(newSummary.prefix(config.maxSummaryLength)), of: turnsToSummarize, startedFrom: memory,
                to: self.memory(for: memory.containerId))
        else {
            Log.debug("[ConversationMemory] Dropped a summary the memory has moved past", category: .retrieval)
            return
        }

        // Update cache and schedule save
        memoryCache[memory.containerId] = updated
        scheduleDebouncedSave(for: memory.containerId)

        let avgImportance = turnsToSummarize.map(\.importanceScore).reduce(0, +) / Float(turnsToSummarize.count)
        Log.info(
            "[ConversationMemory] Background summarization: \(turnsToSummarize.count) low-importance turns (avg: \(String(format: "%.2f", avgImportance))) → \(updated.summary.count) chars",
            category: .retrieval)
    }

    /// `current` with the turns a summary was written from replaced by that summary, keeping any turn added while it
    /// was being written (through 5.9 those were lost). Nil when another summary, or another device, got there first.
    static func applying(
        summary: String, of summarized: [MemoryTurn], startedFrom snapshot: ConversationMemory,
        to current: ConversationMemory
    ) -> ConversationMemory? {
        let done = Set(summarized.map(\.id))
        guard current.summary == snapshot.summary, done.isSubset(of: current.recentTurns.map(\.id)) else { return nil }
        var updated = current
        updated.summary = summary
        updated.recentTurns.removeAll { done.contains($0.id) }
        updated.totalTurnsSummarized += summarized.count
        updated.lastUpdated = Date()
        return updated
    }

    // MARK: - Summarization

    /// Generate a summary using Apple Foundation Models
    private func generateSummary(for text: String) async -> String {
        #if canImport(FoundationModels)
            do {
                let model = SystemLanguageModel.default
                guard !DirectModelCallsForTesting.isOn, model.isAvailable else {
                    return extractiveSummary(from: text)
                }

                // Built with an explicit model and instructions, not the bare `LanguageModelSession()`.
                // Every service that used the bare initialiser failed deterministically with
                // ParsingError / "Session ended without producing a response", while every path built
                // through `FoundationModelSessionFactory` (which supplies `model:` and `instructions:`)
                // succeeded. Confirmed on an empty library with the one-word query "Test" and zero
                // retrieved chunks, which rules out content, guardrails, context size and token caps.
                // An Instruments capture of the Foundation Models template shows `assets: ""` on exactly
                // these responses, consistent with a session that never received its model assets.
                let session = LanguageModelSession(
                    model: SystemLanguageModel.default,
                    instructions: Instructions("You summarise conversation history. Be concise and factual.")
                )
                let prompt = """
                    Summarize this conversation concisely, preserving key facts, decisions, and topics discussed.
                    Focus on information that would be relevant for follow-up questions.
                    Keep the summary under 200 words.

                    Conversation:
                    \(text)

                    Summary:
                    """

                let response = try await session.respond(to: prompt)
                return response.content.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
            } catch {
                Log.warning(
                    "[ConversationMemory] LLM summarization failed: \(error). Using extractive fallback.",
                    category: .retrieval)
                return extractiveSummary(from: text)
            }
        #else
            return extractiveSummary(from: text)
        #endif
    }

    /// Extractive fallback when LLM is unavailable
    private func extractiveSummary(from text: String) -> String {
        // Simple extractive summary: take first sentence of each turn's answer
        let lines = text.components(separatedBy: "\n")
        var summary: [String] = []

        for line in lines {
            if line.hasPrefix("A: ") {
                let answer = String(line.dropFirst(3))
                if let firstSentence = answer.components(separatedBy: ". ").first {
                    summary.append(firstSentence)
                }
            }
        }

        return summary.prefix(5).joined(separator: ". ") + "."
    }

    // MARK: - Entity & Topic Extraction

    /// Extract named entities from text (simple NLP approach)
    private func extractEntities(from text: String) -> [String] {
        var entities: [String] = []

        // Extract capitalized phrases (potential proper nouns)
        let words = text.components(separatedBy: .whitespaces)
        var currentPhrase: [String] = []

        for word in words {
            let cleaned = word.trimmingCharacters(in: .punctuationCharacters)
            guard !cleaned.isEmpty else { continue }

            guard let firstChar = cleaned.first else { continue }
            if firstChar.isUppercase, cleaned.count > 1 {
                currentPhrase.append(cleaned)
            } else {
                if currentPhrase.count >= 1 {
                    let phrase = currentPhrase.joined(separator: " ")
                    // Filter out common sentence starters
                    let commonStarters = [
                        "The", "This", "That", "It", "I", "We", "You", "He", "She", "They", "What", "How", "Why",
                        "When", "Where", "Is", "Are", "Was", "Were", "If", "For", "To", "A", "An",
                    ]
                    if !commonStarters.contains(phrase), phrase.count > 2 {
                        entities.append(phrase)
                    }
                }
                currentPhrase = []
            }
        }

        // Add any remaining phrase
        if currentPhrase.count >= 1 {
            let phrase = currentPhrase.joined(separator: " ")
            entities.append(phrase)
        }

        return Array(Set(entities))
    }

    /// Extract topics from a query
    private func extractTopics(from query: String) -> [String] {
        // Remove question words and extract key noun phrases
        let stopWords: Set<String> = [
            "what", "how", "why", "when", "where", "who", "which", "is", "are", "was", "were", "do", "does", "did",
            "can", "could", "would", "should", "the", "a", "an", "to", "for", "of", "in", "on", "at", "by", "with",
            "about", "this", "that", "it", "i", "me", "my", "you", "your",
        ]

        let words = query.lowercased()
            .components(separatedBy: .whitespaces)
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { !$0.isEmpty && !stopWords.contains($0) && $0.count > 2 }

        return Array(Set(words).prefix(5))
    }

    /// Extract key facts from an assistant response
    private func extractFacts(from response: String) -> [String] {
        // Extract sentences that contain definitive statements
        let sentences = response.components(separatedBy: ". ")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // Take first 3 sentences as key facts (simple heuristic)
        return Array(sentences.prefix(3).map { $0 + "." })
    }

    // MARK: - Persistence

    private func memoryURL(for containerId: UUID) -> URL {
        AppSupportPaths.baseDir().appendingPathComponent("conversation_memory_\(containerId.uuidString).json")
    }

    private func saveMemory(_ memory: ConversationMemory) {
        guard !removedLibraries.contains(memory.containerId) else { return }
        let url = memoryURL(for: memory.containerId)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(memory)
            let containerId = memory.containerId
            writesOnTheirWay[containerId, default: 0] += 1
            Self.writeQueue.async {
                do {
                    try WorkspaceSyncService.coordinatedWriteData(data, to: url)
                } catch {
                    Log.error("[ConversationMemory] Failed to save memory: \(error)", category: .retrieval)
                }
                let date = Self.modificationDate(of: url)
                Task { @MainActor in
                    self.writesOnTheirWay[containerId, default: 1] -= 1
                    self.knownFileDates[containerId] = date
                }
            }
        } catch {
            Log.error("[ConversationMemory] Failed to encode memory: \(error)", category: .retrieval)
        }
    }

    private func loadMemory(for containerId: UUID) -> ConversationMemory? {
        let url = memoryURL(for: containerId)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        // Before the read, so a change during it is seen next time, and a file that can't be read is tried once.
        knownFileDates[containerId] = Self.modificationDate(of: url)

        do {
            let data = try WorkspaceSyncService.coordinatedReadData(from: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(ConversationMemory.self, from: data)
        } catch {
            Log.error("[ConversationMemory] Failed to load memory: \(error)", category: .retrieval)
            return nil
        }
    }
}

// MARK: - Fallback for Pre-iOS 26

/// Stub implementation for devices without FoundationModels
@available(iOS, deprecated: 26.0, message: "Use ConversationMemoryService on iOS 26+")
final class ConversationMemoryServiceUnavailable {
    static let shared = ConversationMemoryServiceUnavailable()
    private init() {}

    func memory(for _: UUID) -> ConversationMemory? { nil }
    func addTurn(userQuery _: String, assistantResponse _: String, for _: UUID) async {}
    func contextInjection(for _: UUID) -> String { "" }
    func clearMemory(for _: UUID) {}
    func removeMemory(for _: UUID) {}
}
