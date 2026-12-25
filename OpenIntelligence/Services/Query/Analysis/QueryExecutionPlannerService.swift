import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

enum QueryExecutionMode: String, Sendable {
    case conversational
    case directLookup
    case standardRetrieval
    case decomposedRetrieval
    case agenticRetrieval

    var displayName: String {
        switch self {
        case .conversational: return "Conversational"
        case .directLookup: return "Direct Lookup"
        case .standardRetrieval: return "Standard Retrieval"
        case .decomposedRetrieval: return "Decomposed Retrieval"
        case .agenticRetrieval: return "Agentic Retrieval"
        }
    }
}

struct QueryExecutionPlan: Sendable {
    let query: String
    let profile: QueryProfile
    let needsRetrieval: Bool
    let executionMode: QueryExecutionMode
    let preferLiteralQuery: Bool
    let useToolCalling: Bool
    let useStructuredEvidenceLookup: Bool
    let searchQueries: [String]
    let subqueries: [String]
    let reasoning: String

    var shouldDecompose: Bool {
        executionMode == .decomposedRetrieval
    }

    var shouldAutoEscalateToAgentic: Bool {
        executionMode == .decomposedRetrieval || executionMode == .agenticRetrieval
    }
}

final class QueryExecutionPlannerService {
    static let shared = QueryExecutionPlannerService()

    private nonisolated static let conversationalPhrases: [String] = [
        "hello", "hi", "hey", "thanks", "thank you", "bye", "goodbye",
        "how are you", "what's your name", "who are you", "help", "what can you do",
        "good morning", "good afternoon", "good evening", "good night",
    ]

    /// Words that can stand beside a greeting or a thank-you without asking anything.
    private nonisolated static let smallTalkWords: Set<String> = [
        "there", "you", "so", "much", "very", "a", "lot", "again", "everyone", "all", "for", "your", "the", "that",
        "this", "that's", "is", "was", "it", "really", "just", "help", "helps", "helped", "helpful", "great", "good",
        "nice", "perfect", "awesome", "ok", "okay", "got", "now",
    ]

    private static let decompositionMarkers: [String] = [
        "compare", "versus", " vs ", "difference between", "similarities between",
        "across all", "pros and cons", "advantages and disadvantages", "why", "explain why",
        "as well as", "in addition", "along with",
    ]

    private static let searchStopWords: Set<String> = [
        "what", "how", "why", "when", "where", "who", "which", "does", "do", "is",
        "are", "was", "were", "the", "a", "an", "of", "in", "to", "for", "and",
        "or", "on", "with", "this", "that", "these", "those", "about", "please",
        "tell", "show", "give", "me", "mean", "means", "meaning",
    ]

    /// Plans made in the last two minutes, by question, mode and tool calling (5.8). One Deep Think question asked for
    /// the same plan three times (choosing the mode, `decideIfRetrievalNeeded`, `generateSearchQueries`), each a model
    /// call: 8.6, 6.4 and 7.1 s on the owner's iPhone on 2026-11-04. The planner samples with the default options, so
    /// the three were three draws of the same answer; one draw now serves all three, which also keeps them in step.
    private var recentPlans: [String: (plan: QueryExecutionPlan, madeAt: Date)] = [:]
    private var plansInFlight: [String: Task<QueryExecutionPlan, Never>] = [:]
    private static let planReuseSeconds: TimeInterval = 120
    #if DEBUG
        /// Told each question whose plan is about to be asked of the model, for the tests that count those calls.
        var willAskModel: ((String) -> Void)?
    #endif

    /// - Parameter asksModel: false plans by the rules alone, at once. That plan isn't kept for the next two minutes, in
    ///   which the library can get its first document.
    func buildPlan(
        for query: String,
        profile: QueryProfile? = nil,
        requestedQualityMode: RAGQualityMode = .standard,
        allowToolCalling: Bool = true,
        asksModel: Bool = true
    ) async -> QueryExecutionPlan {
        guard asksModel else {
            return await makePlan(
                for: query, profile: profile, requestedQualityMode: requestedQualityMode,
                allowToolCalling: allowToolCalling, asksModel: false)
        }
        let key = "\(requestedQualityMode.rawValue)|\(allowToolCalling)|\(query)"
        if let recent = recentPlans[key], Date().timeIntervalSince(recent.madeAt) < Self.planReuseSeconds {
            VerificationJournal.record("planner.reused", ["mode": requestedQualityMode.rawValue])
            return recent.plan
        }
        if let running = plansInFlight[key] {
            VerificationJournal.record("planner.reused", ["mode": requestedQualityMode.rawValue, "waited": "true"])
            return await running.value
        }
        // `shared` lives for the whole launch, so the task holds it strongly.
        let task = Task { () -> QueryExecutionPlan in
            await self.makePlan(
                for: query, profile: profile, requestedQualityMode: requestedQualityMode,
                allowToolCalling: allowToolCalling, asksModel: true)
        }
        plansInFlight[key] = task
        let plan = await task.value
        plansInFlight[key] = nil
        recentPlans = recentPlans.filter { Date().timeIntervalSince($0.value.madeAt) < Self.planReuseSeconds }
        recentPlans[key] = (plan, Date())
        return plan
    }

    private func makePlan(
        for query: String,
        profile: QueryProfile?,
        requestedQualityMode: RAGQualityMode,
        allowToolCalling: Bool,
        asksModel: Bool
    ) async -> QueryExecutionPlan {
        let resolvedProfile: QueryProfile
        if let profile {
            resolvedProfile = profile
        } else {
            resolvedProfile = await QueryProfileService.shared.buildProfile(for: query, routingEnabled: false)
        }

        #if DEBUG
        if asksModel { willAskModel?(query) }
        #endif
        #if canImport(FoundationModels)
        if asksModel, #available(iOS 26.0, *),
           let planned = await buildFoundationModelPlan(
                for: query,
                profile: resolvedProfile,
                requestedQualityMode: requestedQualityMode,
                allowToolCalling: allowToolCalling
           )
        {
            return planned
        }
        #endif

        return buildHeuristicPlan(
            for: query,
            profile: resolvedProfile,
            requestedQualityMode: requestedQualityMode,
            allowToolCalling: allowToolCalling
        )
    }

    /// A greeting or a question to the app itself, the only kind answered without the documents. The whole message has
    /// to be one of the phrases, since "history" begins with "hi", or a short greeting or thank-you with nothing else in
    /// it but small talk ("Hi there", "Thanks, that helps").
    nonisolated static func isConversational(_ query: String) -> Bool {
        let edges = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let text = query.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").trimmingCharacters(in: edges)
        if conversationalPhrases.contains(text) { return true }
        guard text.split(whereSeparator: \.isWhitespace).count <= 8 else { return false }

        let greetings: Set<String> = ["hello", "hi", "hey", "thanks", "thank", "bye", "goodbye"]
        var greets = false
        for part in text.components(separatedBy: CharacterSet(charactersIn: ",.!?;\n")) {
            let clause = part.trimmingCharacters(in: edges)
            let words = clause.split(whereSeparator: \.isWhitespace).map(String.init)
            if words.contains(where: greetings.contains) { greets = true }
            guard conversationalPhrases.contains(clause)
                || words.allSatisfy({ greetings.contains($0) || smallTalkWords.contains($0) })
            else { return false }
        }
        return greets
    }

    /// Whether a message is only small talk, for the one place that has no passages to answer from
    /// (`RAGService.mayAnswerWithoutPassages`, 5.9.1). Wider than `isConversational`, which also decides that the
    /// documents aren't searched: "Great" in a library with documents still reads them.
    ///
    /// Every clause has to be made whole of the phrases in `SmallTalk`, so one word that isn't in them ("Good evening,
    /// what is my rent?") makes the message a question. One phrase has to be clear: a message with nothing but words that
    /// mean something else too ("Toll", "Tack", "Vale", "Nice") is a question and is searched, and "Toll, danke!" isn't.
    ///
    /// It's a list because no rule by word class held (NLTagger on macOS 27.2, 2026-12-24): "Good evening" is tagged as
    /// "Late fee" is, "Can you help me?" as "Can you sublet?" is, and Swedish, Russian, Vietnamese, Chinese, Japanese and
    /// Korean come back as unclassified words. A greeting it doesn't hold gets the empty library's own words, which is
    /// the safe way to be wrong.
    nonisolated static func isSmallTalk(_ message: String) -> Bool {
        if isConversational(message) { return true }
        var isClear = false
        var clause = ""
        for character in message + "\n" {
            guard SmallTalk.clauseEnds.contains(character) else {
                clause.append(character)
                continue
            }
            let words = SmallTalk.words(in: clause)
            clause = ""
            guard !words.isEmpty else { continue }
            // "Good." answers, and "Good?" asks about something.
            let asks = "?\u{FF1F}\u{061F}".contains(character)
            guard words.count <= 12, let clear = SmallTalk.isClear(words[...], asks: asks, isStart: true) else {
                return false
            }
            isClear = isClear || clear
        }
        return isClear
    }

    /// Greetings, thanks, goodbyes, short replies and requests for help, in the languages Apple's on-device model
    /// writes. Each is a whole utterance that names nothing in the world. Bare "yes" and "no" are left out: they answer
    /// something asked before.
    private nonisolated enum SmallTalk {
        struct Word {
            /// Without case, accents, width, emoji or dashes, so "Qué tal" and "que tal" are the same, and "nasılsın" is
            /// "nasilsin".
            let folded: String
            /// With its marks, which Vietnamese words differ by: "chào bạn" greets and "chào bán" offers for sale.
            let marked: String
        }

        static let clauseEnds = Set<Character>(
            ".,!?;:\n\r\u{2026}\u{00BF}\u{00A1}\u{3001}\u{3002}\u{FF01}\u{FF1F}\u{FF0C}\u{FF1B}\u{FF1A}\u{060C}\u{061F}")

        static func words(in clause: String) -> [Word] {
            clause.replacingOccurrences(of: "\u{2019}", with: "'")
                .split { !$0.isLetter && !$0.isNumber && $0 != "'" }
                .map { word in
                    Word(
                        folded: word.replacingOccurrences(of: "\u{0131}", with: "i")
                            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil),
                        marked: word.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
                            .precomposedStringWithCanonicalMapping)
                }
        }

        /// Nil when the words aren't made whole of phrases, and otherwise whether one of the phrases is clear. `asks`
        /// leaves out the replies, which a question mark turns into a question about something.
        static func isClear(_ words: ArraySlice<Word>, asks: Bool, isStart: Bool) -> Bool? {
            guard !words.isEmpty else { return false }
            var answer: Bool?
            for count in 1...words.count {
                let phrase = words.prefix(count).map(\.folded).joined(separator: " ")
                let marked = words.prefix(count).map(\.marked).joined(separator: " ")
                let clear =
                    openers.contains(phrase) || markedOpeners.contains(marked)
                    || (!asks && (replies.contains(phrase) || markedReplies.contains(marked)))
                guard
                    clear || (!asks && unclear.contains(phrase)) || (!isStart && additions.contains(phrase)),
                    let rest = isClear(words.dropFirst(count), asks: asks, isStart: false)
                else { continue }
                if clear || rest { return true }
                answer = false
            }
            return answer
        }

        private static func table(_ phrases: String..., marked: Bool = false) -> Set<String> {
            Set(
                phrases.flatMap { $0.split(separator: "|") }
                    .map { words(in: String($0)).map { marked ? $0.marked : $0.folded }.joined(separator: " ") })
        }

        /// What can follow a phrase ("Hi there", "How are you today?") and is no small talk by itself.
        private static let additions = table("there|everyone|again|today|please")

        /// Greetings and remarks that are also an ordinary word, in their own language or another: a toll, a tack, a vale,
        /// the prima facie case, the city of Nice, a Spanish wave ("ola"), Catalan health ("salut"), Polish yes ("tak"),
        /// Chinese for finding out ("了解"). They count beside a clear phrase and not alone.
        private static let unclear = table(
            "nice|super|tak|tack|toppen|perfekt|toll|prima|verstanden|servus|goed|geweldig|begrepen",
            "génial|parfait|compris|salut|coucou|genial|perfecto|vale|entendido|estupendo|buenas",
            "perfetto|ottimo|bene|benissimo|capito|fantastico|ótimo|perfeito|entendi|ola|oi|tamam|harika|了解")

        private static let markedOpeners = table(
            "olá|xin chào|chào bạn|chào buổi sáng|chào buổi tối|tạm biệt|bạn khỏe không|bạn khoẻ không",
            "bạn có khỏe không|bạn có khoẻ không|bạn có thể giúp tôi không|bạn là ai",
            marked: true)

        private static let markedReplies = table("cảm ơn|cám ơn|cảm ơn bạn|cám ơn bạn|tuyệt vời", marked: true)

        /// Greetings, goodbyes and "can you help me".
        private static let openers = table(
            // English
            "hi|hello|hey|hiya|howdy|yo|greetings|good morning|good afternoon|good evening|good night|good day",
            "how are you|how are you doing|how's it going|how is it going|how do you do|what's up",
            "nice to meet you|good to see you|bye|goodbye|see you|see you later|see you soon|take care|have a nice day",
            "have a good day|who are you|what can you do|what's your name|help|help me|please help me|i need help",
            "i need some help|i need your help|can you help|can you help me|can you please help me|could you help",
            "could you help me|could you please help me|will you help me|would you help me",
            // Danish, Norwegian, Swedish
            "hej|hejsan|hei|hallo|hallå|godmorgen|god morgen|god morgon|goddag|god dag|god eftermiddag|god aften",
            "godaften|god kveld|god kväll|godnat|god nat|god natt|farvel|hej då|ha det|ha det bra|hvordan har du det",
            "hvordan går det|hur mår du|hur är läget|kan du hjælpe mig|kan du hjelpe meg|kan du hjälpa mig|hjälp mig",
            "hvem er du|vem är du",
            // German, Dutch
            "guten tag|guten morgen|guten abend|gute nacht|grüß gott|moin|tschüss|tschüß|auf wiedersehen",
            "wer bist du|wie geht es dir|wie geht es ihnen|wie geht's|wie gehts|kannst du mir helfen",
            "können sie mir helfen|hilfe",
            "hoi|goedemorgen|goedemiddag|goedenavond|goedendag|goedenacht|welterusten|tot ziens|doei|hoe gaat het",
            "hoe gaat het met je|hoe gaat het met u|kun je me helpen|kan je me helpen|kunt u me helpen",
            "wie ben je|wie ben jij|wie bent u",
            // French, Spanish, Italian, Portuguese
            "bonjour|bonsoir|bonne nuit|bonne journée|au revoir|à bientôt|ça va|comment ça va|qui es-tu|tu es qui",
            "qui êtes-vous|comment vas-tu|comment allez-vous|peux-tu m'aider|tu peux m'aider|pouvez-vous m'aider",
            "aide-moi|aidez-moi",
            "hola|buenos días|buenas tardes|buenas noches|adiós|hasta luego|hasta pronto|quién eres|quién es usted",
            "qué tal|cómo estás|cómo está|cómo está usted|puedes ayudarme|me puedes ayudar|puede ayudarme",
            "me puede ayudar|ayúdame|ayuda",
            "ciao|buongiorno|buon giorno|buonasera|buona sera|buonanotte|buona notte|arrivederci|a presto",
            "chi sei|come stai|come sta|come va|puoi aiutarmi|mi puoi aiutare|può aiutarmi|mi può aiutare|aiutami|aiuto",
            "bom dia|boa tarde|boa noite|tchau|adeus|até logo|até mais|tudo bem|tudo bom|como vai|como vai você",
            "quem é você|quem és tu|como você está|pode me ajudar|você pode me ajudar|podes ajudar-me|me ajude|ajuda",
            // Turkish
            "merhaba|selam|günaydın|iyi günler|iyi akşamlar|iyi geceler|hoşça kal|nasılsın|nasılsınız",
            "kimsin|sen kimsin|kimsiniz|siz kimsiniz",
            "bana yardım edebilir misin|bana yardım edebilir misiniz|yardım edebilir misin|yardım edebilir misiniz",
            // Japanese, Korean, Chinese
            "こんにちは|こんばんは|おはよう|おはようございます|おやすみ|おやすみなさい|はじめまして|さようなら|またね",
            "あなたは誰|あなたは誰ですか|お元気ですか|元気ですか|手伝って|手伝ってください|手伝ってくれますか|助けて|助けてください",
            "안녕|안녕하세요|안녕하십니까|안녕히 계세요|좋은 아침|좋은 아침이에요|잘 지내|잘 지내세요|어떻게 지내세요",
            "도와줘|도와주세요|도와줄 수 있어|도와주실 수 있나요|누구세요|당신은 누구세요|당신은 누구입니까|넌 누구야|너는 누구야",
            "你好|您好|你们好|你們好|大家好|早安|早上好|下午好|晚上好|晚安|再见|再見|你好吗|你好嗎|帮帮我|幫幫我",
            "你是谁|你是誰|您是谁|您是誰|你能帮我吗|你能幫我嗎|可以帮我吗|可以幫我嗎|你可以帮我吗|你可以幫我嗎")

        /// Thanks and short replies.
        private static let replies = table(
            "thanks|thank you|thx|thanks a lot|thanks so much|thank you so much|thank you very much|many thanks|ok|okay",
            "great|good|cool|perfect|awesome|excellent|amazing|wonderful|lovely|very good|very nice|well done",
            "good job|great job|got it|sounds good|understood|i see|never mind|no problem|no worries|you're welcome",
            "all good|alright|all right",
            "mange tak|tusind tak|takk|tusen takk|tack så mycket|tusen tack",
            "danke|danke schön|danke sehr|danke dir|vielen dank|sehr gut|alles klar",
            "dank je|dank je wel|dankjewel|dank u|dank u wel|bedankt|heel goed",
            "merci|merci beaucoup|d'accord|très bien",
            "gracias|muchas gracias|de acuerdo|muy bien",
            "grazie|grazie mille|molte grazie|va bene|molto bene",
            "obrigado|obrigada|muito obrigado|muito obrigada|está bem",
            "teşekkürler|teşekkür ederim|sağ ol",
            "ありがとう|ありがとうございます|どうもありがとう|どうもありがとうございます|わかりました|了解です|すごい|いいね|素晴らしい",
            "감사합니다|고마워|고마워요|고맙습니다|좋아|좋아요|알겠습니다",
            "谢谢|謝謝|谢谢你|謝謝你|多谢|多謝|好的|太好了|很好|明白了")
    }

    private func buildHeuristicPlan(
        for query: String,
        profile: QueryProfile,
        requestedQualityMode: RAGQualityMode,
        allowToolCalling: Bool
    ) -> QueryExecutionPlan {
        let normalized = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.isConversational(query) {
            return QueryExecutionPlan(
                query: query,
                profile: profile,
                needsRetrieval: false,
                executionMode: .conversational,
                preferLiteralQuery: true,
                useToolCalling: false,
                useStructuredEvidenceLookup: false,
                searchQueries: [query],
                subqueries: [],
                reasoning: "Conversational/meta query - no document retrieval needed"
            )
        }

        let preferLiteralQuery = profile.isSimpleGroundedLookup
        let decompositionNeeded = shouldDecompose(query: normalized, profile: profile)
        let useStructuredEvidenceLookup = profile.answerIntent.isExtractiveFirst

        let executionMode: QueryExecutionMode
        if preferLiteralQuery {
            executionMode = .directLookup
        } else if decompositionNeeded {
            executionMode = requestedQualityMode.canonical == .standard ? .decomposedRetrieval : .agenticRetrieval
        } else if requestedQualityMode.usesAgenticOrchestrator {
            executionMode = .agenticRetrieval
        } else {
            executionMode = .standardRetrieval
        }

        let searchQueries = normalizedSearchQueries(
            query,
            profile: profile,
            executionMode: executionMode
        )

        let subqueries = executionMode == .decomposedRetrieval || executionMode == .agenticRetrieval
            ? normalizedSubqueries(for: query, profile: profile)
            : []

        let useToolCalling = allowToolCalling
            && requestedQualityMode.usesAgenticOrchestrator
            && !preferLiteralQuery
            && executionMode != .conversational

        let reasoning: String
        switch executionMode {
        case .conversational:
            reasoning = "Conversational query"
        case .directLookup:
            reasoning = "Extractive/manual lookup - keep entities and wording literal"
        case .standardRetrieval:
            reasoning = "Single focused grounded retrieval"
        case .decomposedRetrieval:
            reasoning = "Multi-part query - decompose into searchable sub-questions"
        case .agenticRetrieval:
            reasoning = "Deep/maximum mode - use agentic retrieval with shared search plan"
        }

        return QueryExecutionPlan(
            query: query,
            profile: profile,
            needsRetrieval: true,
            executionMode: executionMode,
            preferLiteralQuery: preferLiteralQuery,
            useToolCalling: useToolCalling,
            useStructuredEvidenceLookup: useStructuredEvidenceLookup,
            searchQueries: searchQueries,
            subqueries: subqueries,
            reasoning: reasoning
        )
    }

    private func shouldDecompose(query: String, profile: QueryProfile) -> Bool {
        if profile.answerIntent == .compare || profile.answerIntent == .investigate || profile.answerIntent == .findings {
            return true
        }

        if profile.reasoningComplexity.suggestedMode == .agentic,
           profile.reasoningComplexity.complexity == .complex
        {
            return true
        }

        if Self.decompositionMarkers.contains(where: { query.contains($0) }) {
            return true
        }

        return query.filter { $0 == "?" }.count > 1
    }

    private func normalizedSearchQueries(
        _ query: String,
        profile: QueryProfile,
        executionMode: QueryExecutionMode
    ) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var queries: [String] = [trimmed]
        let terms = distilledSearchTerms(from: trimmed)
        if !terms.isEmpty {
            queries.append(terms.joined(separator: " "))
        }

        if executionMode == .decomposedRetrieval || executionMode == .agenticRetrieval {
            for subquery in normalizedSubqueries(for: trimmed, profile: profile) {
                queries.append(subquery)
            }
        }

        if profile.answerIntent == .lookup || profile.answerIntent == .tableLookup {
            if !terms.isEmpty {
                queries.append((terms + ["specification"]).joined(separator: " "))
                queries.append((terms + ["table"]).joined(separator: " "))
            }
        }

        return deduplicatedQueries(queries, originalQuery: trimmed)
    }

    private func normalizedSubqueries(for query: String, profile: QueryProfile) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var subqueries: [String] = []
        let lower = trimmed.lowercased()

        if lower.contains(" compare ") || lower.contains(" versus ") || lower.contains(" vs ") {
            let separators = [" compare ", " versus ", " vs "]
            for separator in separators where lower.contains(separator) {
                let parts = trimmed.components(separatedBy: separator)
                let normalizedParts = parts
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if normalizedParts.count >= 2 {
                    subqueries.append("details about \(normalizedParts[0])")
                    subqueries.append("details about \(normalizedParts[1])")
                    subqueries.append("differences between \(normalizedParts[0]) and \(normalizedParts[1])")
                    break
                }
            }
        }

        if subqueries.isEmpty {
            let clauses = trimmed
                .components(separatedBy: CharacterSet(charactersIn: "?;"))
                .flatMap { clause in
                    clause.components(separatedBy: " and ")
                }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.split(whereSeparator: { $0.isWhitespace }).count >= 3 }

            if clauses.count >= 2 {
                subqueries.append(contentsOf: clauses.prefix(4))
            }
        }

        if subqueries.isEmpty {
            let terms = distilledSearchTerms(from: trimmed)
            if !terms.isEmpty {
                let topic = terms.prefix(4).joined(separator: " ")
                switch profile.answerIntent {
                case .compare:
                    subqueries = ["key facts \(topic)", "differences \(topic)", "limitations \(topic)"]
                case .investigate, .findings:
                    subqueries = ["evidence \(topic)", "key findings \(topic)", "warnings exceptions \(topic)"]
                default:
                    subqueries = ["key facts \(topic)", "details \(topic)"]
                }
            }
        }

        return deduplicatedQueries(subqueries, originalQuery: trimmed)
            .prefix(4)
            .map { $0 }
    }

    private func distilledSearchTerms(from query: String) -> [String] {
        query.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count > 2 && !Self.searchStopWords.contains($0) }
    }

    private func deduplicatedQueries(_ candidates: [String], originalQuery: String) -> [String] {
        var seen = Set<String>()
        var deduped: [String] = []

        for candidate in candidates {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let normalized = trimmed.lowercased()
            guard seen.insert(normalized).inserted else { continue }
            deduped.append(trimmed)
        }

        if deduped.isEmpty {
            return [originalQuery]
        }

        return Array(deduped.prefix(5))
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
private extension QueryExecutionPlannerService {
    @Generable
    struct GuidedQueryExecutionPlan {
        var needsRetrieval: Bool
        var executionMode: String
        var preferLiteralQuery: Bool
        var useToolCalling: Bool
        var useStructuredEvidenceLookup: Bool
        var searchQueries: [String]
        var subqueries: [String]
        var reasoning: String
    }

    func buildFoundationModelPlan(
        for query: String,
        profile: QueryProfile,
        requestedQualityMode: RAGQualityMode,
        allowToolCalling: Bool
    ) async -> QueryExecutionPlan? {
        guard !DirectModelCallsForTesting.isOn, SystemLanguageModel.default.availability == .available else {
            return nil
        }
        // In the background the plan comes from the rules (5.8, 2026-11-19). Apple's model has a small budget for an
        // app in the background, and the planner spent it before the answer could: on the owner's iPhone the planning
        // call was refused at 10:39:14, which already left the rules' plan, and the answer's own call was refused next.
        // Skipping the call gives the plan a refusal gave, and leaves the budget to the call that writes the answer.
        if DeviceCapabilityService.isAppInBackground {
            Log.info("[QueryPlanner] In the background: the rules plan this question (no model call)", category: .retrieval)
            return nil
        }

        let instructions = Instructions(
            "You are a retrieval execution planner for a document QA engine. Return a compact, retrieval-first plan. Only skip retrieval for obvious greetings or assistant-meta requests. Keep entities, colors, units, model numbers, and codes literal."
        )

        let session = LanguageModelSession(
            model: SystemLanguageModel.default,
            instructions: instructions
        )
        session.prewarm(promptPrefix: Prompt("Question:\nExecution mode:"))

        let prompt = """
        Question: \(query)
        Requested quality mode: \(requestedQualityMode.displayName)
        Tool calling allowed: \(allowToolCalling ? "yes" : "no")

        Query profile:
        - word count: \(profile.wordCount)
        - trivial: \(profile.isTrivial)
        - answer intent: \(profile.answerIntent.rawValue)
        - search intent: \(profile.searchIntent.rawValue)
        - routing type: \(profile.routingClassification.queryType.rawValue)
        - reasoning complexity: \(profile.reasoningComplexity.complexity.rawValue)
        - reasoning mode: \(profile.reasoningComplexity.suggestedMode.rawValue)

        Execution mode must be one of:
        - conversational
        - direct_lookup
        - standard_retrieval
        - decomposed_retrieval
        - agentic_retrieval

        Rules:
        - This is a retrieval-first engine.
        - direct_lookup is for literal manual/spec/table/state lookups.
        - decomposed_retrieval is for multi-part or compare/investigate questions that need sub-questions.
        - agentic_retrieval is for deep exploratory reasoning when the requested mode already allows it.
        - searchQueries must be concrete and searchable, with literal entities preserved.
        - subqueries should be empty unless decomposition is clearly useful.
        - useToolCalling should be false for direct lookups and false when tool calling is not allowed.
        """

        do {
            let planned = try await session.respond(
                to: prompt,
                generating: GuidedQueryExecutionPlan.self
            )
            let content = planned.content

            let executionMode: QueryExecutionMode
            switch content.executionMode.lowercased() {
            case "conversational":
                executionMode = .conversational
            case "direct_lookup":
                executionMode = .directLookup
            case "decomposed_retrieval":
                executionMode = .decomposedRetrieval
            case "agentic_retrieval":
                executionMode = .agenticRetrieval
            default:
                executionMode = .standardRetrieval
            }

            return QueryExecutionPlan(
                query: query,
                profile: profile,
                // The model may skip the documents only where the rule above agrees (2026-12-24: its word alone sent a
                // question about the documents to be answered from general knowledge).
                needsRetrieval: content.needsRetrieval || !Self.isConversational(query),
                executionMode: executionMode,
                preferLiteralQuery: content.preferLiteralQuery,
                useToolCalling: allowToolCalling && content.useToolCalling,
                useStructuredEvidenceLookup: content.useStructuredEvidenceLookup,
                searchQueries: deduplicatedQueries(content.searchQueries.isEmpty ? [query] : content.searchQueries, originalQuery: query),
                subqueries: deduplicatedQueries(content.subqueries, originalQuery: query),
                reasoning: content.reasoning.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
            )
        } catch {
            Log.warning("[QueryPlanner] Foundation Models planning failed: \(error.localizedDescription)", category: .retrieval)
            return nil
        }
    }
}
#endif
