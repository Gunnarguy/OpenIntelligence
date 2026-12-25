//
//  Glossary.swift
//  OpenIntelligence
//
//  Every piece of vocabulary the app puts on screen, defined twice: once for someone
//  who has never heard the word, and once for someone who wants the mechanism.
//
//  Why both registers live in one place. The app shows "38 TOPS", "32/batch",
//  "768 search", "16-core ANE", "Chunks" and "Vectors" on the screen a new user reaches
//  ninety seconds after install. Those figures are real and they are the point of the
//  product, but unexplained they read as a wall, and the screen built to earn trust can
//  lose it instead. The fix is not to remove the numbers. It is to make every one of them
//  answer for itself where it already sits.
//
//  Two registers rather than one, because the audience genuinely splits and a single
//  middle register serves neither half. `plain` never uses a term this file defines
//  elsewhere unless it links to it, which `GlossaryTests` enforces. `technical` is free
//  to name types, models and dimensions.
//
//  This is the only definition of these words in the app. Popovers, the glossary screen
//  and the onboarding card all read from here, so a definition cannot drift between
//  surfaces. `HowItWorksView` remains the narrative explanation of the pipeline; this is
//  the reference for individual words, and the two are deliberately not copies.
//
//  Every technical claim below was verified against code on 2026-08-11. Where the app
//  cannot know something, the definition says so rather than rounding up: `tops` states
//  that the figure is a lookup and not a measurement, and `neuralEngine` states that
//  Core ML keeps the scheduling decision. Do not add a speed figure here without a
//  measurement and the hardware it came from.
//

import Foundation

// MARK: - Sections

/// The three questions a user actually has, in the order they have them.
enum GlossarySection: String, CaseIterable, Identifiable, Sendable {
    case pipeline
    case hardware
    case answering
    case trust

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pipeline: return "What happens to your files"
        case .hardware: return "The words about your device"
        case .answering: return "When an answer gets written"
        case .trust: return "How you know an answer is right"
        }
    }

    var icon: String {
        switch self {
        case .pipeline: return "square.and.arrow.down"
        case .hardware: return "cpu"
        case .answering: return "text.bubble"
        case .trust: return "checkmark.shield"
        }
    }
}

// MARK: - Term

/// One word, defined in both registers.
struct GlossaryTerm: Sendable, Identifiable, Hashable {
    let id: GlossaryTermID
    let term: String
    let icon: String
    let section: GlossarySection

    /// For someone who has not met the word. No term defined elsewhere in this file may
    /// appear here unless it is also in `seeAlso`, which is what keeps a plain definition
    /// from quietly becoming a technical one.
    let plain: String

    /// For someone who wants the mechanism. Free to name types, models and dimensions.
    let technical: String

    /// Related terms, rendered as tappable rows under the definition.
    let seeAlso: [GlossaryTermID]

    /// Extra words that should find this term in search, for the cases where the label on
    /// screen and the name in the head are not the same word.
    let synonyms: [String]

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (lhs: GlossaryTerm, rhs: GlossaryTerm) -> Bool { lhs.id == rhs.id }
}

// MARK: - Identifiers

/// The set of defined words.
///
/// Definitions hang off this enum through one exhaustive `switch` rather than living in a
/// dictionary keyed by string. That is deliberate: a call site cannot name a term that
/// does not exist, lookup cannot fail, and adding a case is a compile error until it has
/// both registers written. The previous shape of this problem in the app was a
/// `(title, explanation)` popover whose strings were typed at each of its three call
/// sites, which is exactly how the same word ends up defined two ways.
enum GlossaryTermID: String, CaseIterable, Identifiable, Sendable {
    // What happens to your files
    case words
    case extraction
    case chunk
    case vector
    case index
    case ocr
    case hybridSearch
    case reranking
    case citation
    case rag
    case importTime

    // The words about your device
    case chip
    case neuralEngine
    case tops
    case embedBatch
    case searchBatch
    case unifiedMemory
    case gpuProfile

    // When an answer gets written
    case languageModel
    case token
    case contextWindow
    case onDevice
    case privateCloudCompute
    case temperature
    case qualityMode
    case selfRAG
    case routing

    // How you know an answer is right
    case confidence
    case fidelity
    case verificationGates
    case abstained

    var id: String { rawValue }
}

// MARK: - Definitions

extension GlossaryTermID {
    fileprivate static var onDeviceWindowJournalled = false

    /// The window Apple's on-device model reports on this device (5.7). Through 5.6 the Glossary said 4,096 tokens
    /// for every device, the figure in Apple's documentation, while a Mac on macOS 27 reports 8,192 (measured
    /// 2026-10-05 on an M3 Pro, `SystemLanguageModel.default.contextSize`, and a longer prompt was refused).
    fileprivate static var onDeviceWindow: String {
        if !onDeviceWindowJournalled {
            // The figure the Glossary was given (5.8 journal), once per launch.
            onDeviceWindowJournalled = true
            VerificationJournal.record(
                "glossary.contextWindow",
                ["tokens": FoundationModelTokenBudget.reportedOnDeviceContextSize.map { "\($0)" } ?? "none"])
        }
        if let size = FoundationModelTokenBudget.reportedOnDeviceContextSize {
            return "\(size.formatted(.number)) tokens on this device"
        }
        return "a size the device reports, and none here, where Apple's model isn't available"
    }

    /// Where the figures come from, for the technical register. No device's figure is written here: until 2026-11-17
    /// this said an iPhone 16 Pro Max on iOS 27 reports 4,096, and that iPhone reported 8,192 from iOS 27.2.1 on.
    /// 2026-11-17: Apple's "Detecting available Apple Foundation Models" gives 4K to 8K for AFM 3 Core and 8K for AFM 3
    /// Core Advanced; TN3193's 4,096 is kept beside it.
    fileprivate static let documentedWindows = "Apple's TN3193 documents 4,096 tokens, and its page on detecting the on-device models gives 4K to 8K for AFM 3 Core and 8K for AFM 3 Core Advanced. The window differs by device and system version, so the app asks the device for it instead of assuming one."

    var definition: GlossaryTerm {
        switch self {

        // MARK: What happens to your files

        case .words:
            return GlossaryTerm(
                id: self,
                term: "Words",
                icon: "textformat",
                section: .pipeline,
                plain: "How much text came out of your files. It is counted after the app reads them, so a scanned page contributes the words the app could actually make out rather than the words printed on the paper.",
                technical: "Summed `totalWords` across the documents in this import, measured post-extraction. OCR confidence and layout parsing both move this number, which is why it can differ from a word count taken in another app.",
                seeAlso: [.extraction, .ocr, .importTime],
                synonyms: ["word count", "length", "size"]
            )

        case .extraction:
            return GlossaryTerm(
                id: self,
                term: "Extract",
                icon: "doc.text",
                section: .pipeline,
                plain: "Getting the text out of a file. A PDF made on a computer already contains text and is read straight through. A photo or a scan is a picture of text, so the letters have to be recognized first.",
                technical: "PDFKit for text-layer PDFs, Vision for image pages, and format-specific parsers for Office files, code and transcripts. Structure is preserved on the way through: a table arrives as rows and a heading stays a heading rather than dissolving into a paragraph.",
                seeAlso: [.ocr, .chunk, .words],
                synonyms: ["parse", "read", "import", "pdf"]
            )

        case .chunk:
            return GlossaryTerm(
                id: self,
                term: "Chunk",
                icon: "square.split.2x2",
                section: .pipeline,
                plain: "A passage. The app splits each document into pieces small enough to search precisely and large enough to still make sense on their own, then searches the pieces instead of the whole file. A short report might become forty of them.",
                // Corrected 2026-08-11. This said "an optional semantic pass that places a break
                // where cosine similarity between adjacent sentences drops below a threshold".
                // That pass exists and never runs: `SemanticChunker.embeddingService` is declared
                // at line 67 and is assigned nowhere in the repository, so
                // `detectEmbeddingBoundaries` returns an empty array at its own guard on every
                // path. The chunker itself records this, emitting the warning "Embedding service
                // unavailable - using linguistic boundaries only". Writing "optional" implied it
                // sometimes runs, which is the same shape of claim this glossary was built to
                // stop making. What actually runs is described below, including that the phrase
                // list is English only.
                technical: "Sentence-boundary chunking to a target size, with extra breaks at detected section headings and at ten hardcoded English transition phrases such as \"However,\" and \"In conclusion,\". Each chunk keeps the section and heading it came from. Embedding-based boundary detection is implemented but inactive, because the chunker is never given an embedding service.",
                seeAlso: [.vector, .index, .extraction],
                synonyms: ["passage", "segment", "split", "chunking", "chunks"]
            )

        case .vector:
            return GlossaryTerm(
                id: self,
                term: "Vector",
                icon: "brain.head.profile",
                section: .pipeline,
                plain: "A list of numbers standing for what a passage means. Two passages about the same thing get similar numbers, and that is how the app finds the right paragraph when you didn't use the document's exact words.",
                // Corrected 2026-12-24: this named three other embedding providers. Library Settings offers none of them;
                // `EmbeddingService` still reads a library made with Apple's word vectors (`nl_embedding`).
                technical: "384 dimensions per passage by default, from IBM's Granite small english r2 through Core ML (MiniLM-L6-v2 through 5.7). A library from an early version may still use Apple's word vectors, at 512. Settings → About shows the default for a new library, and each library's Library Settings shows its own. Retrieval compares your question's vector against stored passage vectors by cosine similarity, which is the semantic half of the search whichever model produced them.",
                seeAlso: [.chunk, .hybridSearch, .neuralEngine],
                synonyms: ["embedding", "embeddings", "vectors", "semantic", "dimension"]
            )

        case .index:
            return GlossaryTerm(
                id: self,
                term: "Index",
                icon: "magnifyingglass",
                section: .pipeline,
                plain: "The searchable copy the app builds once, up front. It's the reason an answer comes back in a moment rather than the app rereading every document each time you ask a question.",
                // Deliberately says "per library" and not "local". Both indexes are
                // per-library, by separate mechanisms: the vector store is one file per
                // container, `vector_database_<containerId>.json`, while FTS5 isolates by a
                // `containerId` column in one database. A library shared through iCloud
                // syncs its index along with it, so a flat "lives locally" claim here would
                // be wrong for exactly the libraries a user is most careful about.
                technical: "Two indexes over the same passages: a vector store for meaning and a SQLite FTS5 table for exact terms. Both are kept per library, so a question reads only the library it's asked in.",
                seeAlso: [.chunk, .hybridSearch, .onDevice],
                synonyms: ["indexing", "database", "store", "search index"]
            )

        case .ocr:
            return GlossaryTerm(
                id: self,
                term: "OCR",
                icon: "eye",
                section: .pipeline,
                plain: "Reading letters off a picture. A scan or a photograph of a page holds no text at all, only an image of text, so the shapes have to be recognized before anything can be searched.",
                technical: "Apple's Vision framework. Pages render at an adaptive 360 to 432 DPI and go through `RecognizeDocumentsRequest`, which reads a page as a document and returns its structure rather than a bag of strings.",
                seeAlso: [.extraction, .words],
                synonyms: ["scan", "scanned", "vision", "recognition", "photo", "image"]
            )

        case .hybridSearch:
            return GlossaryTerm(
                id: self,
                term: "Hybrid search",
                icon: "arrow.triangle.merge",
                section: .pipeline,
                plain: "The app searches two ways at once and merges the results. Meaning finds \"what is the warranty policy\". Exact words find \"SKU 4417-B\". Neither one on its own finds both.",
                technical: "Dense vector similarity and BM25 lexical scoring run in parallel, then merge by reciprocal rank fusion before the shortlist is reranked. The two halves fail differently, which is the reason for keeping both.",
                seeAlso: [.vector, .reranking, .index],
                synonyms: ["bm25", "keyword", "lexical", "rrf", "fusion", "retrieval", "search"]
            )

        case .reranking:
            return GlossaryTerm(
                id: self,
                term: "Reranking",
                icon: "arrow.up.arrow.down",
                section: .pipeline,
                plain: "A second, more careful look at the passages the search turned up, moving the ones that genuinely answer your question to the top. The first pass is fast and rough, so this one only ever sees the shortlist.",
                technical: "A cross-encoder scores your question and a passage together in a single pass, rather than comparing two vectors that were built independently. The shipped model is IBM's `granite-embedding-reranker-english-r2` under Core ML (it replaced `ms-marco-TinyBERT-L2-v2` in 5.8). It starts on the CPU, and the form that asks for the Neural Engine takes over once it has loaded.",
                seeAlso: [.hybridSearch, .citation],
                synonyms: ["rerank", "cross-encoder", "ranking", "reorder"]
            )

        case .citation:
            return GlossaryTerm(
                id: self,
                term: "Citation",
                icon: "quote.opening",
                section: .pipeline,
                plain: "The link under an answer back to the passage it came from. Tapping it shows you the real text inside your own document, which is how you check an answer instead of trusting it.",
                technical: "Answers are assembled from retrieved passages and carry the source and position of each. The `[S1]`, `[S2]`… markers the model writes inline and the numbered source chips shown under the answer share one numbering: `[S3]` in the text is the same source as chip #3, not a separate reference. When the passages don't support an answer, Standard can withhold it. Deep Think and Maximum usually label it, and can withhold an answer about a state or an exact value.",
                seeAlso: [.rag, .reranking],
                synonyms: ["source", "sources", "reference", "evidence", "cited"]
            )

        case .rag:
            return GlossaryTerm(
                id: self,
                term: "RAG",
                icon: "point.3.filled.connected.trianglepath.dotted",
                section: .pipeline,
                plain: "Retrieval-augmented generation. The app finds the relevant passages in your files first, then asks a language model to answer using only those. The model isn't remembering your documents. It's reading passages handed to it a moment earlier.",
                technical: "Retrieve, rerank, pack, generate. The model reads only what the search found, not your whole library. When what it finds doesn't match the question, the app can say so instead of answering. In Standard, when the library has no documents or the search finds nothing, a question asked in the app gets the model's own answer, marked No Sources.",
                seeAlso: [.citation, .languageModel, .contextWindow],
                synonyms: ["retrieval augmented generation", "pipeline", "how it works"]
            )

        case .importTime:
            return GlossaryTerm(
                id: self,
                term: "Time",
                icon: "clock",
                section: .pipeline,
                plain: "How long this import took from start to finish, on this device. It covers reading the files, splitting them up, indexing them and writing the result to storage.",
                technical: "Wall clock from the first document being queued to the last reaching `.complete`. Batch sizes and concurrency are derived from the device, so the same files import at different speeds on different hardware.",
                seeAlso: [.embedBatch, .chip],
                synonyms: ["duration", "elapsed", "speed", "how long"]
            )

        // MARK: The words about your device

        case .chip:
            return GlossaryTerm(
                id: self,
                term: "Chip",
                icon: "cpu",
                section: .hardware,
                plain: "The processor in this device. The app works out which one it is and sizes its own work to match, so it does more per second on newer hardware instead of running the same way everywhere.",
                technical: "The name Metal gives the GPU on any device (\"Apple A18 Pro GPU\", \"Apple M3 Pro\"). Where Metal gives none, the Mac's CPU brand string or Apple's Tech Specs for an iPhone or iPad identifier (`AppleDeviceCatalog`). The ceilings the app sets follow the device identifier's tier and the memory the system reports.",
                seeAlso: [.neuralEngine, .unifiedMemory, .tops],
                synonyms: ["processor", "silicon", "soc", "a19", "m4", "apple silicon"]
            )

        case .neuralEngine:
            return GlossaryTerm(
                id: self,
                term: "Neural Engine",
                icon: "cpu.fill",
                section: .hardware,
                plain: "A part of the chip built for machine learning. The app asks for it, along with the processor and sometimes the graphics chip, when it turns your documents into searchable vectors.",
                technical: "16 cores on most Apple Intelligence chips, in Apple's specs. The Ultra chips have 32, and some of the newest chips, such as the A20 Pro, have two 16-core engines. Apple's specs for each chip give its count. The app asks Core ML for it through each model's `MLModelConfiguration.computeUnits`, and Core ML makes the final scheduling decision, so this is a stated preference rather than a guarantee that the Neural Engine ran. On every platform the app embeds with Core ML, and the Simulator runs it on the CPU.",
                seeAlso: [.tops, .chip, .vector],
                synonyms: ["ane", "npu", "16-core", "core ml", "coreml"]
            )

        case .tops:
            return GlossaryTerm(
                id: self,
                term: "TOPS",
                icon: "sparkles",
                section: .hardware,
                plain: "Trillions of operations per second. It's Apple's rating for the Neural Engine in a chip, in the way horsepower is a rating for an engine. Apple gives the number for some chips only, so on the others the app shows none rather than an estimate.",
                technical: "Apple's published figure, looked up by chip and not measured on your device. Apple's newsroom states one for A12 and A12X (5), A14 (11), A15 (15.8), A16 (nearly 17), M1 (11), M1 Ultra (22), M2, M2 Pro and M2 Max (15.8), M2 Ultra (31.6) and M4 (38). The A12Z, A13, A17 Pro, A18, A19, A20, M3, M5 and M6 announcements give none (M6's says only \"up to 2x the peak compute\"), so the app shows none for them. Apple exposes no live Neural Engine occupancy API, so no app can report real utilisation.",
                seeAlso: [.neuralEngine, .chip],
                synonyms: ["tera operations", "38 tops", "npu", "throughput", "rating"]
            )

        case .embedBatch:
            return GlossaryTerm(
                id: self,
                term: "Embed batch",
                icon: "square.grid.3x3",
                section: .hardware,
                plain: "How many passages an import hands over together before it reports progress. The model still embeds each passage on its own, with several running side by side.",
                technical: "`embeddingBatchSize` in `DeviceCapabilityService`: the embedding concurrency, at least 16, used by `EmbeddingService` to slice an import for progress reports. Each prediction embeds one passage. `CoreMLSentenceEmbeddingProvider` runs more than 4 in parallel tasks.",
                seeAlso: [.vector, .searchBatch, .unifiedMemory],
                synonyms: ["batch", "batch size", "32/batch", "per batch"]
            )

        case .searchBatch:
            return GlossaryTerm(
                id: self,
                term: "Search batch",
                icon: "magnifyingglass",
                section: .hardware,
                plain: "On most devices, once a library holds enough passages, the app compares all of them against your question in one block instead of one at a time. Devices that can't run Apple Intelligence compare them one at a time.",
                technical: "`batchMatrixMultiplyThreshold`: from this many passages the CPU scores the whole library with one `vDSP_mmul` in `BNNSVectorDatabase` (16 to 100 by device tier, and never on a device below Apple Intelligence's tiers). Under Performance and Full Power a library of 1,000 passages or more goes to Metal instead, unless the import is a background one without the GPU.",
                seeAlso: [.vector, .embedBatch, .hybridSearch],
                synonyms: ["matrix", "one pass", "similarity", "vdsp", "accelerate"]
            )

        case .unifiedMemory:
            return GlossaryTerm(
                id: self,
                term: "Unified memory",
                icon: "memorychip",
                section: .hardware,
                plain: "Memory that the processor, the graphics cores and the Neural Engine share, so work doesn't have to be copied between them. On the larger chips more of it lets more of your library be in flight at once.",
                technical: "Read from `ProcessInfo.physicalMemory` and shown to a tenth of a gigabyte (a value within 0.05 of a whole number shows as whole). Apple publishes no memory figure for any iPhone. On every Mac, and on an iPad or iPhone in the app's top tier, it scales some concurrency ceilings, and on every device it bounds how many full-resolution PDF pages are held at once.",
                seeAlso: [.chip, .embedBatch, .gpuProfile],
                synonyms: ["ram", "memory", "gb", "shared memory"]
            )

        case .gpuProfile:
            return GlossaryTerm(
                id: self,
                term: "GPU profile",
                icon: "gauge.with.needle",
                section: .hardware,
                plain: "Which parts of the chip the app's own work may use: its embedding model, searches of a large library, and an extra cleanup pass over scanned PDF pages. Settings, Device & Performance, lists what each profile changes on your device. Apple's frameworks make the final choice. A higher profile isn't automatically faster.",
                technical: "Four discrete profiles rather than a percentage, because Apple's frameworks keep final hardware scheduling control and a percentage would imply precision the app can't deliver. `GPUExecutionProfile.engagement` builds the Settings list from the rules the app runs. `maxSafeGPUAccelerationLevel` is the device's ceiling. With `BackgroundGPUAllowance` it decides which profiles let an import keep the GPU in the background. The per-device batch sizes and embedding concurrency were lowered after Metal command-buffer crashes (`DeviceCapabilityService`). On an M3 Pro Mac the app's Metal search was slower than Accelerate's `vDSP_mmul` at every size measured (2026-10-19), which is why Balanced, which keeps search on the CPU, is the default. Answers from Apple's model work the same way in every profile.",
                seeAlso: [.unifiedMemory, .chip, .neuralEngine],
                synonyms: ["gpu", "metal", "acceleration", "efficiency", "performance", "maximum"]
            )

        // MARK: When an answer gets written

        case .languageModel:
            return GlossaryTerm(
                id: self,
                term: "Language model",
                icon: "text.bubble",
                section: .answering,
                plain: "The part that turns found passages into sentences. Everything before it is search. It sees your question and the passages the search returned, and nothing else from your library.",
                technical: "Apple's on-device Foundation Model by default, through the FoundationModels framework. Each session has a fixed window (\(Self.onDeviceWindow)), which is why what retrieval selects matters more than the size of the model.",
                seeAlso: [.rag, .contextWindow, .token, .temperature],
                synonyms: ["llm", "model", "foundation model", "apple intelligence", "generation"]
            )

        case .token:
            return GlossaryTerm(
                id: self,
                term: "Token",
                icon: "number",
                section: .answering,
                plain: "The unit a language model reads and writes in, roughly three quarters of a word. It matters because a model can only hold so many at a time, and that ceiling (\(Self.onDeviceWindow)) limits how much can be considered at once.",
                technical: DeviceCapabilities.pccRoutingCompiledIn
                    ? "Apple's on-device model holds a fixed number of tokens per session: \(Self.onDeviceWindow). \(Self.documentedWindows) Private Cloud Compute reports its own window at runtime and Settings shows the live figure. Either budget covers the instructions, the retrieved passages, your question and the answer together."
                    : "Apple's on-device model holds a fixed number of tokens per session: \(Self.onDeviceWindow). \(Self.documentedWindows) That one budget covers the instructions, the retrieved passages, your question and the answer together.",
                seeAlso: [.contextWindow, .languageModel],
                synonyms: ["tokens", "4096", "8192", "budget", "limit"]
            )

        case .contextWindow:
            return GlossaryTerm(
                id: self,
                term: "Context window",
                icon: "rectangle.compress.vertical",
                section: .answering,
                plain: "The most a model can hold in mind at once: instructions, the passages found in your files, your question and its answer, all sharing the same space. When a question needs more than fits, something has to be left out, which is why finding the right passages matters more than having a bigger model.",
                technical: DeviceCapabilities.pccRoutingCompiledIn
                    ? "A fixed size per session: \(Self.onDeviceWindow). \(Self.documentedWindows) Private Cloud Compute reports its own window at runtime. Retrieved passages are selected and trimmed to fit the active window before generation begins."
                    : "A fixed size per session: \(Self.onDeviceWindow). \(Self.documentedWindows) Retrieved passages are selected and trimmed to fit it before generation begins.",
                seeAlso: [.token, .languageModel, .privateCloudCompute],
                synonyms: ["context", "window", "context length", "4096", "8192", "packing"]
            )

        case .onDevice:
            return GlossaryTerm(
                id: self,
                term: "On-device",
                icon: "iphone",
                section: .answering,
                plain: "It happened here, on this phone or Mac. No account and no server. Turn off Wi-Fi and cellular and everything described on this screen still works, apart from the one optional step below.",
                // Scoped to the answer path on purpose. The app does have one other network
                // path, iCloud sync for libraries you deliberately share, and an
                // unqualified "nothing uses the network" would be false for it. This is the
                // same framing `HowItWorksView` uses, verified 2026-08-10.
                technical: "Reading, splitting, embedding, indexing, retrieval and ranking have no network path. The only outbound call in the answer path is Private Cloud Compute, gated on your permission. Sharing a library through iCloud is separate, opt in, and not part of answering a question.",
                seeAlso: [.privateCloudCompute, .routing, .index, .languageModel],
                synonyms: ["local", "offline", "private", "no server", "no upload", "airplane mode"]
            )

        case .privateCloudCompute:
            return GlossaryTerm(
                id: self,
                term: "Private Cloud Compute",
                icon: "cloud",
                section: .answering,
                plain: (DeviceCapabilities.pccRoutingCompiledIn ? "" : "Not in this version: support is built and arrives with iOS and macOS 27. Every answer is written on this device. When it is on: ") + "Apple's servers. They can write an answer too big for this device, a Deep Think or Maximum answer from more than one document, or every answer if you pick them in the model picker. Only with your permission, unless you allowed it without asking. Your files aren't uploaded, but your question, your recent conversation and the passages the answer needs are.",
                technical: "Only the writing step goes there, unless Private Cloud Compute is picked in the model picker, and then a Deep Think or Maximum answer's working steps can go there too. The prompt holds the question and, in Standard, the recent conversation, which is left out when the question is about documents you name. `CloudEvidenceMinimizer` bounds the evidence sent with it to a selected set of source IDs, names, page numbers and passage text. The consent sheet comes first, unless you allowed it without asking, and its Show Details lists the provider, the model, the prompt and context sizes, the chunk count and the total estimated bytes. Setting routing to On-Device means this path is never taken.",
                seeAlso: [.onDevice, .routing, .contextWindow, .languageModel],
                synonyms: ["pcc", "cloud", "apple", "consent", "routing", "escalate"]
            )

        case .temperature:
            return GlossaryTerm(
                id: self,
                term: "Temperature",
                icon: "thermometer.medium",
                section: .answering,
                plain: "How much the model is allowed to vary its wording. Low keeps answers close to the source and repeatable. High makes them read more freely and less predictably.",
                technical: "Sampling temperature on the generation session. Retrieval and ranking sit entirely upstream and are unaffected by it, so this changes how an answer reads rather than what was found in your files.",
                seeAlso: [.languageModel, .token],
                synonyms: ["sampling", "creativity", "randomness", "top p", "top k"]
            )

        case .qualityMode:
            return GlossaryTerm(
                id: self,
                term: "Quality mode",
                icon: "gauge.medium",
                section: .answering,
                plain: "Standard, Deep Think, or Maximum: how much work the app puts into one answer. Standard reads and answers in a single pass. Deep Think and Maximum can search again, check their own draft, and take longer to do it.",
                technical: "Deep Think and Maximum route through an agentic loop instead of a single retrieve-then-write pass: they search several phrasings of the question, then can reason over what they found in up to 8 sessions (Deep Think) or up to 50 (Maximum), which is the reason Maximum is the slowest of the three. Every mode runs the verification gates below. Standard can withhold an answer that fails them. Deep Think and Maximum usually label it, and can withhold an answer about a state or an exact value.",
                seeAlso: [.selfRAG, .verificationGates, .contextWindow],
                synonyms: ["standard", "deep think", "maximum", "mode", "modes"]
            )

        case .selfRAG:
            return GlossaryTerm(
                id: self,
                term: "Self-checking",
                icon: "arrow.triangle.2.circlepath",
                section: .answering,
                plain: "The app grading its own draft before showing it to you, and trying again if it doesn't hold up. Deep Think and Maximum can retrieve, write, check what they wrote against the evidence, and search again several times rather than answering on the first attempt.",
                technical: "An agentic loop bounded by a session count and a confidence threshold. Deep Think's chain stops at 8 sessions on every device and Maximum's at 50, and research rounds can follow Deep Think's chain. The confidence Deep Think aims for is 95% on every device with Apple Intelligence. Each pass can retrieve more evidence, rewrite the query, or accept the draft. `AgenticPolicyService.verificationAction` decides to accept, retry or escalate once the chain has run.",
                seeAlso: [.qualityMode, .verificationGates, .confidence],
                synonyms: ["agentic", "agentic orchestrator", "self-rag", "iterative retrieval", "agentic loop"]
            )

        case .routing:
            return GlossaryTerm(
                id: self,
                term: "Routing",
                icon: "signpost.right.and.left",
                section: .answering,
                plain: DeviceCapabilities.pccRoutingCompiledIn
                    ? "The decision behind every answer about where it gets written: on this device, or on Apple's Private Cloud Compute, only with your permission. You can pin it to always stay on-device in Settings."
                    : "The decision behind every answer about where it gets written. In this version the answer is always on this device. Private Cloud Compute is built and arrives with iOS and macOS 27, and the picker already lets you pin routing to On-Device for then.",
                technical: "On-Device, Private Cloud Compute, and Hybrid (decided per query from the evidence actually retrieved) are the three routes most people see. Setting routing to On-Device removes Private Cloud Compute as an option entirely rather than merely preferring the other path.",
                seeAlso: [.onDevice, .privateCloudCompute],
                synonyms: ["route", "routed", "hybrid"]
            )

        case .confidence:
            return GlossaryTerm(
                id: self,
                term: "Confidence",
                icon: "percent",
                section: .trust,
                plain: "A percentage the app works out for an answer. In Standard it comes mostly from how closely the best passage matches your question. In Deep Think and Maximum it comes from how far their reasoning got and a check of the finished answer. It isn't the chance that the answer is right, and a longer answer doesn't score higher.",
                technical: "Standard: 50% the best passage's score, 20% how many passages, 20% how many of the library's documents they come from, and 10% the length of the question. A reasoning chain's comes from its progress and a self-check, Maximum's loop from its sessions' progress blended with that check, and other routes from 50% answer relevance and 50% citations, held between 5% and 95%. A value read straight from a passage starts at 85% or more. A failed source check caps it in every mode.",
                seeAlso: [.fidelity, .verificationGates],
                synonyms: ["confidence score", "confident"]
            )

        case .fidelity:
            return GlossaryTerm(
                id: self,
                term: "Fidelity",
                icon: "shield.lefthalf.filled",
                section: .trust,
                plain: "Source-Locked, Partially Supported, Not Enough Evidence or Not Checked: a label for what the checks concluded, shown next to the confidence percentage rather than replacing it. The two can disagree: confidence is a number about the evidence, fidelity is what the checks decided. Not Checked means no check ran on that answer.",
                technical: "Read from the gating decision saved with the answer (`VerificationOutcome`), not computed independently: a failed, missing-citations, abstain or no-sources decision reads as Not Enough Evidence. A low-confidence or fallback decision, or one where only part of the answer held up, reads as Partially Supported. A decision that passed reads as Source-Locked, and no decision reads as Not Checked. Every mode runs the gates, so Not Checked is for an answer no check read, such as one Quotes only wrote.",
                seeAlso: [.confidence, .selfRAG, .citation],
                synonyms: ["source-locked", "partially supported", "not enough evidence", "insufficient evidence", "not checked"]
            )

        case .verificationGates:
            return GlossaryTerm(
                id: self,
                term: "Verification gates",
                icon: "checkmark.seal.fill",
                section: .trust,
                plain: "Checks the app runs on an answer: whether the search covered the question, whether the numbers match the source, whether the wording matches the passages. In Standard a failed check can withhold the answer. In Deep Think and Maximum it usually changes only the label. A live checklist shows the steps while an answer is being written.",
                technical: "`VerificationGateService` runs gates A to I on the written answer in every mode, but H, completeness, passes without judging in Standard. The live checklist is a list of pipeline steps, not those gates, and it varies by mode: Standard's has Intent Formulation, Scope Validation, Data Confidence and Semantic Grounding. Deep Think's and Maximum's are longer and follow their search (Query Expansion, vector and BM25 search, RRF Fusion, MMR) and their reasoning loop. A red \"CHECK FAILED\" badge means a step in it reported a failure.",
                seeAlso: [.selfRAG, .abstained, .qualityMode],
                synonyms: ["verification", "gates", "gate", "anti-hallucination"]
            )

        case .abstained:
            return GlossaryTerm(
                id: self,
                term: "Check failed",
                icon: "hand.raised.fill",
                section: .trust,
                plain: "A red CHECK FAILED badge on the live checklist while an answer is being written, meaning one of its steps reported a failure or a warning. It doesn't always mean you get no answer: the app can retry, or hand back a more cautious one instead.",
                technical: "Set live when a step's own event says it failed, or when a warning follows the last step reached. It is a mid-pipeline signal, not necessarily the terminal outcome. Standard's verification gates report a failure here. In Deep Think and Maximum they run after the answer is written and set its label and warnings instead. What happens next (retry, fall back to a lower-confidence draft, or genuinely decline to answer) is decided afterward, so this badge can be visible before the real outcome is known.",
                seeAlso: [.verificationGates, .selfRAG],
                synonyms: ["abstained", "abstain", "abstention"]
            )
        }
    }
}

// MARK: - Registry

enum Glossary {
    /// Every term, in declaration order.
    static let all: [GlossaryTerm] = GlossaryTermID.allCases.map(\.definition)

    /// Terms in one section, in declaration order.
    static func terms(in section: GlossarySection) -> [GlossaryTerm] {
        all.filter { $0.section == section }
    }

    /// Case-insensitive substring match across the term, both registers and the synonyms.
    ///
    /// Searching the technical register too is deliberate. Someone who types "vDSP" or
    /// "BM25" is looking for the word the code uses, and refusing to match it because the
    /// plain definition avoids jargon would defeat the point of writing two registers.
    static func search(_ query: String) -> [GlossaryTerm] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return all }

        return all.filter { term in
            if term.term.lowercased().contains(needle) { return true }
            if term.plain.lowercased().contains(needle) { return true }
            if term.technical.lowercased().contains(needle) { return true }
            return term.synonyms.contains { $0.lowercased().contains(needle) }
        }
    }
}
