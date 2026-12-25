# How OpenIntelligence Works

OpenIntelligence is an app for iPhone, iPad and Mac that answers questions about documents you add to it, and shows the passage each answer came from. This page explains how, in the order it happens: reading a document, searching it for a question, writing the answer, and checking the answer. It's for anyone who wants to know what the app does with their files, and for anyone reading the code.

Each part is written twice. The block marked **In plain words** needs no background, and the text under it is the technical version, with the names of the types and files. Section 10 is a word bank of the terms.

It describes version 5.9, live on iPhone and iPad since 2026-12-16 and on the Mac since 2026-12-17. "Since 5.8" or "from 5.7" marks something older versions did differently, and "from 5.9.1" marks something the next version does differently from 5.9. A tag such as `[evidence_level: code_verified, ...]` says how a statement was checked and in which file. The line numbers in a tag are from the date or version it names, so look the function up by name. Statements that were wrong in earlier copies of this page are kept, with their corrections, in the record linked at the end.

---

## 00. The whole thing at once

> **In plain words**
>
> Picture a librarian with a small desk. You hand over a stack of your own books. The librarian reads each one and writes index cards about what's on every page. That's the first half of the app, and it happens once, when you add a document.
>
> Then you ask a question. The librarian fetches the cards most likely to answer it and puts them on the desk. **The desk only holds a few pages at a time**, so most of the app's work is choosing which cards go on it.
>
> The librarian writes an answer from what's on the desk, and you watch it being written. When it's finished, a fact-checker compares it with those pages and puts a label on it: Verified, for example, or Unverified with the checks it failed. Under the answer, the Fact Check list marks each claim as found in your documents, partly found or not found. (In 5.9, Standard leaves the ones it didn't find off the list. From 5.9.1 it shows them, as Deep Think and Maximum do.) In Standard, if the checks fail badly enough, the app takes the answer back and says so instead. In Standard, if nothing on the desk answers the question, the librarian is told to say *"that isn't in your documents"* and not to guess.

OpenIntelligence is a retrieval-augmented generation (RAG) system that runs on the device. It parses, chunks, embeds and indexes documents there. For a question it retrieves evidence from that index, packs it into a fixed context window, generates an answer from it, then checks the finished answer against the evidence and labels it.

The answer streams into the chat as it's written in every mode, and the nine checks run once, after it's finished. In Standard they replace the answer with a refusal only under the rule in section 04. Through 5.9 they also kept any claim Gate B marked unsupported out of Standard's Fact Check list. From 5.9.1 the list has every claim with its verdict, in every mode. In Deep Think and Maximum they label the answer and nothing more (from 5.7). The source-only check can still rewrite a lookup's answer, or refuse it, after the writing (section 04). `[evidence_level: code_verified, confidence: exact, evidence_source: ChatScreen+Sending.swift:435, FoundationModelStructuredGenerator.swift:117-158, RAGService+QueryPipeline.swift:934-960 (step 7.5), RAGService+AgenticQuery.swift:801-825, RAGService+AnswerFinishing.swift:1043-1060 (resolvedDisplayResponse), StructuredAnswer.swift:979-1047 (sanitizeForVerification), GroundedAnswerView.swift:71-99, AgenticOrchestrator.swift:40-49, 640-658, read 2026-10-20]`

The first limit on the design is the **context window**: how much text Apple's on-device model can read at once. It's counted in **tokens**, which are pieces of words, a little over one for each English word. The app reads the window from the device. It's 8,192 tokens on a Mac with macOS 27, and on my iPhone 16 Pro Max it was 4,096 on iOS 27.0.1 and has been 8,192 since iOS 27.2.1. When the device doesn't report one, the app assumes 4,096. A document doesn't fit in that, and neither do the top 20 passages of a search once the instructions are counted. The packing, ordering and filtering steps below all exist because of that number. `[evidence_level: code_verified+measured, confidence: exact for the code and high for the two devices, evidence_source: FoundationModelTokenBudget.swift (contextSize, fallback 4,096) at v5.9.0, read 2026-12-24; the iPhone's readings are in Docs/PRIVACY_AND_ROUTING.md, 2026-11-17]`

The second limit is privacy. There's no server of mine to send documents to. For an answer, the app may send Private Cloud Compute the prompt and a cut-down set of passages, once you've allowed it (section 05). So it can't hand a whole library to a larger model, and it has to find the right passages first.

### Four things that make it different

> **In plain words**
>
> 1. **Two filing systems.** Cards are filed by the words on them and by what they're about. The word system files a word by its stem, so "running" also finds "run". "Part number 4021-B" needs the first system, and "How do I change the oil" needs the second.
> 2. **A small desk.** Only a few pages fit, so choosing them well matters most.
> 3. **A late privacy decision.** The app finds your pages first, and then decides whether it needs outside help. If it does, and you've left the permission on Ask when needed, it shows you how much would leave and why before anything does.
> 4. **A fact-checker that's allowed to refuse.** When the checks fail badly enough in Standard, you get a refusal and not a guess.

1. **Two indexes.** SQLite FTS5 with BM25 ranks passages by their words, a memory-mapped vector store ranks them by meaning, and rank fusion merges the two lists. The word index stems words with the Porter tokenizer. The vector store is one flat file of vectors that a search compares with the question one by one. `[evidence_level: code_verified, confidence: exact, evidence_source: SQLiteFullTextService.swift:242-253, BNNSVectorDatabase.swift:1040-1052, 1108-1205, read 2026-10-20]`
2. **A fixed token budget.** Sibling expansion, the order passages go in, and leaving out tool definitions all follow from a window of a few thousand tokens. Contextual compression was built for the same reason and runs in no mode (step 4.7).
3. **Routing after retrieval.** The app decides whether anything leaves the device once it has the evidence, and asks for consent to the payload it's about to send.
4. **Nine verification gates.** They're fixed rules that run on the device, once, after generation. They label the answer, and in Standard they can also force a refusal, under the rule in section 04. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryExits.swift:604-650, read 2026-10-20]`

## 01. How it is built

*One Swift codebase, with no server behind it. This section was read from the source.*

> **In plain words**
>
> There's no website behind this app and no account server. The whole thing is one program that runs on your device. Inside, it has two parts: the screens you touch, and the services underneath that do the reading, searching and answering. The services are the bigger part.

### The six layers

| Layer | What lives there |
|---|---|
| `App/` | Launch, the root view, and a debug validation harness |
| `Core/` | Shared models, protocols and extensions used everywhere |
| `Features/` | Nine user-facing areas: Chat, Documents, Camera, Settings, Diagnostics, Telemetry, Database, Billing, Onboarding |
| `Services/` | Twelve subsystems that do the reading, searching and answering |
| `UI/` | Shared views in `UI/Components/`, among them the cloud consent prompt, the glossary, the import queue overlay and the model status indicator, and the theme in `UI/DesignSystem/` |
| `SDK/` | One entry point to the engine, the start of a reusable boundary and not a finished one. It holds one library and five documents, and from 5.9.1 it can be used as a Swift package from a checkout of the repository |

Beside the six, `OpenIntelligence/` holds `Resources/` (assets, Core ML models, the StoreKit configuration) and the vendored `swift-transformers/` package. `[evidence_level: code_verified, confidence: exact, evidence_source: git ls-tree of OpenIntelligence/, Features/ and UI/ at fb16b601 (5.9's code), read 2026-12-24]`

### The twelve subsystems

| Subsystem | Responsibility |
|---|---|
| `RAG` | Orchestration, retrieval, context packing, verification, safety |
| `Document` | Parsing, OCR, layout, chunking, classification |
| `Infrastructure` | iCloud sync, GPU compute, device capability, background tasks, settings |
| `Agentic` | Multi-session reasoning, conversation memory, Siri intents |
| `Query` | Understanding, rewriting, intent, specification extraction, suggestions |
| `Storage` | SQLite and the full-text index |
| `LLM` | Prompt compilation and model execution |
| `Embedding` | Vector generation across the Core ML and Core AI providers |
| `Evaluation` | The benchmark runner and its metrics |
| `VectorStore` | The memory-mapped vector database |
| `AIPlatform` | Apple Foundation Models: sessions, tools, budgets, capability, routing policy |
| `Billing` | StoreKit, entitlements, quotas |

`RAG` is the largest and `Document` the second largest. The three biggest types, `RAGService`, `DocumentProcessor` and `AgenticOrchestrator`, were each one very long file until 2026-11-05, when I split them by job into smaller ones such as `RAGService+Import.swift`. [Docs/ai/FILE_MAP.md](ai/FILE_MAP.md) says which file holds what.

### What is actually on disk

> **In plain words**
>
> The app keeps one database for all your libraries, with the text of your documents and what it learned about them. Each library also has three files of its own: its passages, their positions on the meaning-map, and a small file of lengths that makes the search quicker. Your saved chats and the bookmarks of unfinished imports are stored too. It all stays on your device, unless you're on a paid plan and keep a library in your own iCloud Drive.

There's one shared SQLite database. A container column keeps each library's rows apart, and there are nine tables:

| Table | Kind | Holds |
|---|---|---|
| `documents` | FTS5 | Whole-document text for full-text search |
| `document_meta` | standard | Counts, dates, size, container |
| `document_content` | standard | Raw text for direct extraction |
| `chunks` | FTS5 | Chunk-level search. Nine columns, of which only `section_title`, `section_path` and `content` are searchable |
| `chunk_structured` | standard | Structured elements recovered from a chunk |
| `chunk_table_rows` | standard | Table rows stored one by one, so a row can be found as a row |
| `document_pages` | FTS5 | Page-level search and context boundaries |
| `semantic_query_cache` | standard | Past questions with their vectors and the passages found, so a repeated question over unchanged documents skips the search |
| `documents_vocab` | fts5vocab | Every word in your documents, across all libraries |

`[evidence_level: code_verified, confidence: exact, evidence_source: SQLiteFullTextService.swift:191-347, SQLiteFullTextService+Statistics.swift (documents_vocab), RAGService+QueryPreparation.swift:180-222 and RAGService+QueryRetrieval.swift:410-429 (what the cache reuses; a question limited to named documents skips it) at v5.9.0, read 2026-12-24]`

Vectors live outside SQLite, in three files per library: `_meta.json` holds the passages and their details, `_vectors.bin` holds the vectors as 32-bit floats one after another, and `_norms.bin` holds their lengths. A new passage's vector is added after the others, in the order passages arrive. There's no search index, clustering or grouping by topic: a search scores the question against every vector in the file and keeps the best. Topic clusters are computed only for the Knowledge Atlas and its visualizations, which are for browsing and play no part in answering. `[evidence_level: code_verified, confidence: exact, evidence_source: BNNSVectorDatabase.swift:1040-1052, 1108-1205, VectorStoreRouter.swift:124-185 (the HNSW route falls back to this store), read 2026-10-20]` `[evidence_level: grep_verified, confidence: exact, evidence_source: no VecturaKit in either Package.resolved, and k-means appears only in AtlasLabeling.swift, LibraryVisualizationEngine.swift, the two Telemetry visualization views and SpatialDocumentAnalyzer.swift, which groups text by its x position to find a page's columns, grep run 2026-10-20]`

The vector file is memory-mapped, which means the system reads the parts a search touches from disk and the app doesn't load it. Since 5.7 the passage file is memory-mapped too. After a load, a library of 144,247 passages took 11 MB of memory on the Mac, and about 330 MB once something asked for every passage. The lengths take 200 KB for 50,000 passages. `[evidence_level: code_verified+measured, confidence: high, evidence_source: the measurements recorded in the header of BNNSVectorDatabase.swift at v5.9.0, read 2026-12-24, not re-measured]`

### How a search physically runs

> **In plain words**
>
> Comparing your question with every card is simple arithmetic, repeated many times. For a small library the processor does it. Past about a thousand cards the graphics chip can do it, because it does thousands of small sums at once. The app hands it over only when the Compute Profile (called GPU Acceleration before 5.8) is set to Performance or Full Power. Efficiency and Balanced, the default, keep it on the processor. Either way the numbers are read straight from the file.

Below 1,000 chunks, similarity is computed with Accelerate's `vDSP_dotpr` directly against the memory-mapped pointer. At 1,000 chunks or more, on the Performance or Full Power profile, the same data goes to a Metal compute shader through an unsafe buffer pointer over the same mapping. Efficiency and Balanced, the default, keep it on the CPU. Neither path copies the embeddings into the app's own memory first. `[evidence_level: code_verified, confidence: exact, evidence_source: BNNSVectorDatabase.swift:1122-1132, DeviceCapabilityService.swift:1123 at v5.9.0, read 2026-12-24]`

## 02. Reading your documents: six steps

*This happens once, when a file is added. A fact that doesn't make it into the index here can't be found later.*

#### Step 1. Get the words out

> **In plain words**
>
> This is easy if the file is a typed document. It's harder if it's a photo of a page, because the app has to look at the picture and read it. Tables are hardest, because *where* a number sits matters as much as the number: "$40" in the price column means something different from "$40" in the shipping column.

**How.** Each file type has its own reader. PDFKit takes a PDF's text layer when there is one it can trust, and Vision reads the page when there isn't. Vision's `RecognizeDocumentsRequest` reads scans, photos and camera captures, and returns tables as rows and columns. Office files are unzipped and their XML parsed. CSV goes through an RFC 4180 parse. Audio and video go through Apple's `SpeechAnalyzer`, in the language the file's name states or else in English. From 5.9.1, on a device that isn't set to English, two short samples of the recording can settle the language. A page image is converted straight from `CIImage` to `CGImage`, without a PNG round trip.

**Why it matters.** Nothing later can recover text this step misses. Skipping the PNG round trip saves memory as well as time, because turning a 400-page PDF into image buffers on a phone can get the app closed by the system.

#### Step 2. Cut it into pieces

> **In plain words**
>
> The document is cut into index-card-sized pieces of about 260 words, and never more than 310. The cards **overlap** slightly, so a sentence that lands on a cut isn't lost. **A table stays in one piece when it fits**, because a number without its column heading means nothing. A table longer than about 380 words is cut between rows, with its heading row repeated on each part, and it also gets a short summary card.

**How.** The chunker aims at 260 words, with a ceiling of 310 and an overlap of up to 50. PDFs, images and CSV files aim at 240 words with an overlap of 45, and code at 180 with 35. A table, list or figure stays one chunk up to 380 words. A longer one is split by rows, with a table's header row repeated in the parts, and each table also gets a summary chunk. In a JSON file each record becomes its own passage. Each chunk carries a prefix naming its document and section before it's embedded. `[evidence_level: code_verified, confidence: exact, evidence_source: SemanticChunker+Chunking.swift (ChunkingConfig), DocumentProcessor+Import.swift:404-432, DocumentProcessor+StructureChunks.swift at v5.9.0, read 2026-12-24]`

**Why 310.** The chunk has to fit under the embedding model's limit of 510 tokens, and a word can be more than one token, so the cap leaves room. The binding limit is counted in tokens at step 4, which splits any chunk over 430. The prefix is there because a chunk read on its own has lost what it's about, and that hurts retrieval.

#### Step 3. Highlight what matters

> **In plain words**
>
> The app goes through each card and marks the names, dates and places on it, and the section heading it came from. In the word search, a match on the section heading or the section path counts for more than a match in ordinary text. The names and dates stay written on the card, and they don't raise its score there.

**How.** Apple's `NLTagger` finds the names. Keywords, authors and section headers are kept on each chunk's record.

**Why.** The chunk index searches three columns, weighted section title 10, section path 5 and body text 1, so a match in a heading ranks higher. The section path is also what the app uses later to work out which chunks are neighbors. `[evidence_level: code_verified, confidence: exact, evidence_source: SQLiteFullTextService.swift:242-253, SQLiteFullTextService+Chunks.swift:732-745 at v5.9.0, read 2026-12-24]`

The code also declares an entity index for linking passages that share a name (`EntityIndexService`). It's never filled, because nothing calls its indexing functions. `[evidence_level: code_verified, confidence: exact, evidence_source: EntityIndexService.swift:92-139, read 2026-10-20]` `[evidence_level: grep_verified, confidence: exact, evidence_source: nothing calls indexChunks, and indexChunk is called only inside it, grep run 2026-10-20]`

#### Step 4. Check it fits

> **In plain words**
>
> The model that places cards on the meaning-map can only read so much of each one. Anything past its limit is ignored, with no warning. So each card is measured first, and a card that's too long is split. This doesn't make citations more precise: they point at the whole card, with its page and a short quote, not at an exact sentence.

**How.** A Rust-backed tokenizer counts every chunk's tokens before it's embedded. Any chunk over 430 tokens (the limit of 510 less 80 kept for the prefix) is split into parts of at most 420, each labeled `[Part N]`. Since 5.8, each part of a table repeats its section path, title and headers. `[evidence_level: code_verified, confidence: exact, evidence_source: DocumentProcessor+TokenLimits.swift:29-36, 230-280 at v5.9.0, read 2026-12-24]`

**Why.** Going over the limit doesn't raise an error. The model reads the first 510 tokens and files the result under the whole chunk, and nothing later can tell. The chunker in step 2, not this pass, records each chunk's character positions in the extracted text, and no citation carries them. A citation names the chunk, with its page and a quote of up to 240 characters.

#### Step 5. Turn meaning into coordinates

> **In plain words**
>
> Imagine a map where things sit near each other if they *mean* similar things. "Dog" and "puppy" are neighbors. "Dog" and "tax return" are on opposite sides of town. This map has 384 directions instead of two, because meaning is more complicated than north and east.
>
> Every card gets a pin on that map. Later your question gets a pin too, and the app fetches the cards pinned nearby. That's how it finds "SAE 0W-20 synthetic" when you asked "what oil does my car take," even though those two phrases share no words.
>
> To find the nearby pins, the app measures the distance from your question's pin to every other pin, which is quick arithmetic for a computer.

**How.** The vectors are 384-dimensional sentence embeddings from IBM's Granite embedding small English R2. It's bundled with the app and runs on the device through Core ML on every platform, and Core ML decides whether a request runs on the Neural Engine, the GPU or the CPU. A library keeps the model it was built with, so one built before 5.8 is rebuilt once. `[evidence_level: code_verified, confidence: high, evidence_source: EmbeddingService.swift EmbeddingProviderDefaults.preferredSentenceProviderId returns coreML; CoreMLSentenceEmbeddingProvider.swift dimension 384; CHANGELOG 5.8 [Indexing] Granite entry]`

**Why 384.** It's small enough to keep a whole library's vectors memory-mapped on a phone, and comparing two of them is one dot product.

**What can change later.** Chunk size, overlap and strategy can change partway through a library, because similarity still works across chunks of different sizes. The embedding model and the vector width can't, because vectors from two models aren't on the same map. So embedding changes are blocked during an import and need a full rebuild.

#### Step 6. File it twice, and leave bookmarks

> **In plain words**
>
> Every card is filed **twice**: once by the words on it, and once by its pin on the meaning-map. The two systems fail in opposite ways. Words are right for "part number 4021-B" and useless for "how do I keep this thing running," and the meaning-map is the reverse.
>
> The app also leaves a bookmark every few pages. A big PDF on a phone gets interrupted often, and without bookmarks you'd start again from page one. The bookmark remembers which *document* it belongs to as well as the page, so a second copy of the same document isn't filed.

**How.** Words go to SQLite FTS5 with a Porter tokenizer and BM25 ranking. From 5.9.1, text written without spaces (Japanese, Chinese, Thai and a few others) is split into words before it's indexed, and so is the question. Through 5.9 a whole run of such text counted as one word. Vectors go to the memory-mapped store and are compared by cosine similarity. Both are kept separate per library. The full-text index is written twice: the whole cleaned document and each of its pages before the text is cut into chunks, then each chunk after its vector is stored. The Porter tokenizer stems words and ignores case, so the word index matches forms of a word and not only its exact spelling. The vectors are added to one flat file in the order chunks arrive, with no index over them. `[evidence_level: code_verified, confidence: exact, evidence_source: DocumentProcessor+Import.swift:353-365, RAGService+Import.swift:324-340, 1160-1210, SQLiteFullTextService.swift:242-253, BNNSVectorDatabase.swift:1036-1048, read 2026-10-20]`

Page-level JSON checkpoints carry a stable document ID. PDFs over 10 MB are read 15 pages at a time and saved after each batch. Since 5.7, text and JSON Lines files over 8 MB are read the same way, in pieces of about 2 MB, with a checkpoint after each piece. From 5.9.1 the overview, tags, suggested questions and learned words of a file read this way come from up to 400 of its passages, once the import queue is empty and the app is in front. Through 5.9 it got the suggested questions and nothing else. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+Streaming.swift:74, DocumentProcessor+Import.swift:37, TextPieceReader.swift:22 at v5.9.0, read 2026-12-24]`

**Why two indexes.** Vector search is good at meaning and weak on exact strings such as part numbers and names. BM25 is the reverse. Running both and merging the results costs less than making one of them do both jobs.

> **In plain words**
>
> **Skimming first.** The app reads the first ten pages before it decides how to cut the document, because a physics textbook and a novel want different cards, and doing it again later is slow.
>
> **Deleted means deleted.** If you have the app on a phone and a laptop and delete a document on one, the other must not bring it back. So a deletion leaves a note saying it was on purpose, and that note wins when the devices disagree.

**Predictive pre-scan.** Before page one, the first 10 pages or 10,000 characters are checked for code, mathematics, lists, tables, columns and the kind of vocabulary. The result is a chunking plan for this document and later imports. Every size the plan suggests (280 to 420 words, with 50 to 70 words of overlap) is above the chunker's limits, so chunking cuts it back to a 260-word target and 50 words of overlap. What the plan still changes is its strategy. For code, mathematics or structured content the smallest chunk is 60 words, for multilingual text at least 100, and either one turns topic detection on, which the code preset otherwise leaves off. Plain prose keeps its document type's preset. `[evidence_level: code_verified, confidence: exact, evidence_source: AdaptiveEmbeddingOptimizer.swift:296-336, DocumentProcessor+Import.swift:404-427, SemanticChunker+Chunking.swift:102-204 (presets and recommended(for:strategyOverride:)), RAGService+SelfTuning.swift:77-87 (chunkingOverride), read 2026-10-20 and again at v5.9.0 on 2026-12-24]`

**Deletion-wins tombstones.** The import queue is a file coordinated through iCloud, so an old copy on one device could bring back a document dismissed on another. A removal writes a tombstone, a small record that is merged before the queue's items and survives an empty queue. Automatic index repair runs one library at a time, and stays off for a library until an explicit import clears it.

## 03. Answering a question

*Six phases, in the order they run. The step numbers are the app's own. They have gaps and letters where a stage was added between two others.*

*This is Standard's path, the default for a new install. Deep Think and Maximum leave it before step 0 and run their own searches and reading loop, described in section 07.* `[evidence_level: code_verified, confidence: exact, evidence_source: SettingsStore.swift:616-624, RAGService+QueryPipeline.swift:210-231, read 2026-10-20]`

*When Apple's model isn't available, the app answers with Quotes only. It runs this path's search and shows up to six excerpts, word for word, and no model writes anything (since 5.8).* `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QuotesOnly.swift, RAGService+QueryPipeline.swift:209-283, 582, RAGService+Generation.swift:85 (excerptBullets) at v5.9.0, read 2026-12-24]`

> **On the number 23**
>
> The app is usually described as a 29-step pipeline: six steps for reading a document and 23 for answering a question. That 23 counts steps 1 to 9 of the published specification. It leaves out step 0, which warms a vocabulary cache before there's a question, and step 10, which draws the finished answer on screen.
>
> The code doesn't match that list exactly. Five stages below aren't in the specification: two vocabulary expansions at 1.5b and 1.5c, a section boost at 3.5, cross-references at 4.6b, and the specification-table search at 4.8. Since 5.8 there's also a check that the answer answers the question (step 6). And some stages that are in the code don't run. Query expansion at 1.5, with 1.5b and 1.5c inside it, and contextual compression at 4.7 run in no mode. Extractive summaries at 5.9 can't run, and extractive answering at 5.10 is switched off. Each step below says why. `[evidence_level: grep_verified, confidence: exact, evidence_source: usesQueryExpansion is read only at RAGService+QueryPipeline.swift:248 and usesContextualCompression only at 253, both in Standard's path, besides a logging dictionary and a Settings screen, and step 5.9's condition is at RAGService+QueryExits.swift:432-437, grep run 2026-10-20 and again at v5.9.0 on 2026-12-24]`

> **In plain words**
>
> 1. **Work out what was asked.**
> 2. **Find candidate cards** in both filing systems at once.
> 3. **Decide which ones survive.**
> 4. **Arrange them on the desk**, because the order changes the answer.
> 5. **Write the answer, then check it.**
> 6. **Show it with sources you can tap.**

### Phase A · Understand the question

> **In plain words**
>
> People don't ask questions in the words that are in the document. You say "what oil does my car take," and the manual says "SAE 0W-20 synthetic, 5.3 quarts," with no word in common. The meaning search (step 2) connects the two. In Standard the app searches with your own words, and asks the model to reword a question only when it's ambiguous. In Deep Think and Maximum it writes the question a few different ways and searches each one (section 07).

Questions and documents often don't share vocabulary, so this phase can reshape the question before the search. In Standard it does little. A lookup is kept as you typed it, any other question is rewritten by the model only when it reads as ambiguous, and the expansion steps below run in no mode. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryPreparation.swift:287-293, 436, QueryRewriterService.swift:83-90, RAGQualityMode.swift:237-243, read 2026-10-20]`

#### Step 1. Resolve what the question refers to

> **In plain words**
>
> The app works out what "it" means. "What about the second one?" can't be searched until you know what the second one *is*, so the app looks back at the conversation.

**How.** When the question is rewritten, the model gets the questions of the last 3 turns that conversation memory holds. No mode or library changes how memory works. Once it holds more than 8 turns it keeps the 3 it rates most important word for word, in time order, and folds the rest into a summary of at most 1,000 characters.

Standard's prompt for the answer carries at most 3 turns, chosen by how relevant they are once more than 2 are held, with each reply cut to 300 characters or less. After them come as much of the summary as the budget allows and up to 5 key topics. With nothing in memory it uses the last 4 messages of the chat. Memory is on by default, and no Settings screen has a switch for it. `[evidence_level: code_verified+grep_verified, confidence: exact, evidence_source: RAGService+QueryPreparation.swift:292-305 (when the rewrite runs), 325-363 (rewriting, min(value, 3) at 337), RAGService+QueryAnswer.swift:599-636 (prompt injection and the 4-message fallback), ConversationMemoryService.swift:134-140 (default: 3 turns, 1,000 characters, threshold 5), 226-230 (configure(with:) has no caller), 296, 363-399 (turns by relevance, replies cut to 300, summary), 402-427 (key topics), 508-539 (the 3 kept, in time order, and the summary cap); SettingsStore.swift:567 (default true) and git grep enableConversationMemory (no Settings view reads it), read 2026-10-27 at 1e4a718]`

Some turns are left out. Since 5.8 a refused answer never goes back into a prompt, and neither does anything from before the library's documents last changed. Since 5.9 a question limited to chosen documents, such as Ask About a Document, neither reads the conversation nor adds to it. `[evidence_level: code_verified, confidence: exact, evidence_source: ConversationMemoryService.swift (ConversationContextRules), RAGService+QueryAnswer.swift:714, RAGService+QueryPreparation.swift:328, RAGService+AnswerFinishing.swift:411 at v5.9.0, read 2026-12-24]`

Deep Think and Maximum read no conversation memory and no chat history. The exception is a question for an exact value whose Deep Think or Maximum run fails for a model reason (unavailable, rate-limited, busy or a failed generation). Standard answers it again, and that run reads both. `[evidence_level: code_verified+grep_verified, confidence: exact, evidence_source: RAGService+QueryPipeline.swift:224 (agentic return), RAGService+AgenticQuery.swift:333-929 (executeAgenticQuery), 899-912 and RAGService+AnswerFinishing.swift:1415-1429 (the precise-value fallback to Standard); git grep for ConversationMemory, conversation and history in AgenticOrchestrator.swift (no read), read 2026-10-27 at 1e4a718; the grep repeated over AgenticOrchestrator*.swift at v5.9.0, 2026-12-24]`

#### Step 1.5. Ask it several ways

> **In plain words**
>
> This step was built to ask the same question in several forms at once, using words the app learned from your documents. **It never runs.** Standard has it switched off, so your question goes into the search as you typed it. Deep Think and Maximum have it switched on, but they leave this path before they reach it. They have their own version: the app writes up to five phrasings and runs a full search for each one (section 07).

**How.** The code generates up to 6, 8 or 12 variants by mode from the library's vocabulary and embeds each one separately. It sits behind `usesQueryExpansion`, which is false in Standard, and Deep Think and Maximum return into the agentic orchestrator before this step. So steps 1.5, 1.5b and 1.5c run in no mode. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGQualityMode.swift:237-252, RAGService+QueryPipeline.swift:210-231, RAGService+QueryPreparation.swift:436-543 (steps 1.5 to 1.5c), AgenticOrchestrator.swift:180, AgenticOrchestrator+Retrieval.swift:785-930, read 2026-10-20]` `[evidence_level: grep_verified, confidence: exact, evidence_source: usesQueryExpansion is read only at RAGService+QueryPipeline.swift:248, grep run 2026-10-20]`

Deep Think's and Maximum's own searches build a wider keyword query as well: the phrasing plus synonyms from the library's vocabulary and up to five of the names from step 1.5c. In a library with its full-text index, which is the normal case, the keyword search runs the phrasing as written and tries the wider query only when that finds nothing. The vector half embeds the phrasing as written. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+ToolHandler.swift:220-288 (performFullRetrievalPipeline), HybridSearchService.swift:246-261, 1230-1265 (searchWithFTS5), read 2026-10-20]`

#### Step 1.5b. Add words this library uses

> **In plain words**
>
> A car manual, a medical file and a legal contract name things differently. The app learns each library's words as it indexes. This step would add them to the question, and it runs in no mode because it's part of step 1.5.

**How.** Vocabulary expansion per library, from terms learned during import. It sits inside step 1.5's block and runs only with it. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryPreparation.swift:472-494, read 2026-10-20]`

#### Step 1.5c. Add known domain terms

> **In plain words**
>
> While it reads your documents, the app also keeps a list of the names in them: people, companies, places, and technical words such as abbreviations. Standard doesn't use it, because this is part of step 1.5 too. Deep Think and Maximum add up to five of those names to a search, and only when a search with the question's own words finds nothing.

**How.** The list is a gazetteer (`GazetteerService`), added on top of the two expansions above. From 5.9.1 it's kept by document, so a deleted document's names go with it, and a file read in pieces adds the names from its sample of up to 400 passages. Through 5.9 it was one list for all libraries that nothing was ever removed from, and a file read in pieces added none. The list 5.9 made is dropped at the first use, because it doesn't say which document a name came from. `[evidence_level: code_verified, confidence: high, evidence_source: GazetteerService.swift extractAndAddTerms, removeTerms and loadIfNeeded; RAGService+ImportEnrichment.swift learnWords; read 2026-12-25]` `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryPreparation.swift:495-516, RAGService+ToolHandler.swift:256-269, HybridSearchService.swift:1253-1265, read 2026-10-20]`

#### Step 1.6. Work out what kind of question it is

> **In plain words**
>
> "What's the tyre pressure" asks for a number. "How do I replace the filter" asks for steps. "Summarise this" asks about a whole document. Each needs a different approach, so the app decides which it has before it searches.

**How.** There are eight intents, chosen by keyword rules with no model call: lookup, table lookup, procedure, compare, summarize, investigate, compute and findings. A question that matches no rule counts as investigate.

**Why.** The intent changes later steps:

- A lookup or table lookup is kept as you typed it, gets the specification-table search (step 4.8), and is packed as its best passage plus matching sentences (step 5). An extracted value can replace the model's answer afterwards. Three things skip generation itself: Deep Think's and Maximum's shortcut for exact values (section 07), Quotes only, and the value the fallback reads straight from a passage.
- Summarize, findings and investigate questions get up to three document summaries beside the detail passages.
- Investigate, compare and findings questions get the section map of step 4.9.

`[evidence_level: code_verified, confidence: exact, evidence_source: QueryEnhancementService.swift:64-146, 342-660, RAGService+QueryPreparation.swift:572, RAGService+QueryContext.swift:719-764, 208, RAGService+QueryAnswer.swift:208-235, read 2026-10-20; the intents again at v5.9.0, 2026-12-24]`

> **Why Standard leaves the question alone**
>
> Most of the rewriting features are switched off in Standard on purpose. HyDE, a hypothetical answer written by the model and used as the search, can pull an exact-value lookup off target, and an automated rewrite can drift from a literal question. Standard still lets the model rewrite a question that isn't a lookup and reads as ambiguous. Deep Think and Maximum switch query expansion and HyDE on, but both sit in this path and those modes leave it first, so no mode runs them. They search several phrasings of their own instead (section 07). `[evidence_level: grep_verified, confidence: exact, evidence_source: usesHyDE is read only at RAGService+QueryPipeline.swift:244 and usesQueryExpansion only at 248, both in Standard's path, besides a logging dictionary and a Settings screen, grep run 2026-10-20 and again at v5.9.0 on 2026-12-24]`

### Phase B · Find candidates

#### Step 2. Put the question on the map

> **In plain words**
>
> The question gets a pin on the meaning-map, so the app can see which cards are nearby.

**How.** In Standard the question becomes one 384-dimensional vector, from the same model as the chunks. In Deep Think and Maximum each search phrasing becomes one vector inside its own search. No mode embeds a hypothetical answer. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryPreparation.swift:611-623, 699, RAGService+ToolHandler.swift:208-212, RAGQualityMode.swift:189-195, read 2026-10-20]`

#### Step 2.5. Route whole-library questions to summaries

> **In plain words**
>
> A question about the *whole* library isn't answered by single cards, because no ten cards can tell you what a hundred documents are about. The app searches its document summaries for those.

**How.** Each document gets one overview, written by Apple's on-device model after the document is saved. (Through 5.9 a PDF over 10 MB, or a text file over 8 MB, got none. From 5.9.1 it gets one from a sample of up to 400 of its passages, and so does such a file that 5.9 imported.) It's asked for 120 words or fewer and cut at 150, and it's stored as one summary passage with content tags and suggested questions beside it. If the model fails or times out, the document's first 150 words are used. When summaries exist and the router reads a question as an overview with a confidence of 0.5 or more, the search runs over the summary passages and not the detail ones. Summaries and the routing are both on by default. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+ImportEnrichment.swift:29-98 (enrichImportedDocument), RAGService+QueryPreparation.swift:880-937 (step 2.5), DocumentSummaryService.swift:232-330, SettingsStore.swift:571-574 at v5.9.0, read 2026-12-24]`

There's one summary per document and no tree above it. The cluster and library levels are declared in the code and never built. `[evidence_level: grep_verified, confidence: exact, evidence_source: .clusterSummary and .librarySummary appear only in their own declarations, grep run 2026-10-20]`

#### Step 3. Search both systems and merge

> **In plain words**
>
> The app searches both filing systems at once, then merges the two lists. The two systems score cards on different scales, like one judge marking out of 10 and another out of 100. So the app **ignores the scores** and uses only the *rankings*. A card that both systems put near the top comes out on top.

**How.** BM25 over FTS5 and cosine similarity over the vector store run side by side, and Reciprocal Rank Fusion merges the two ranked lists. Each list adds its weight divided by (60 + rank + 1). The weights are the library's, 0.50 and 0.50 by default. The kind of question moves them, and they're kept between 0.35 and 0.65, so a lookup searches at 0.45 for meaning and 0.55 for words. The keyword half searches the question itself: as the model reworded it when it was rewritten, and in your own words when it was translated for the vector search. A third list of table rows joins for questions about a specification or a state. `[evidence_level: code_verified, confidence: exact, evidence_source: HybridSearchService.swift:1209-1245, 1320-1341, RAGEngine.swift:1024-1040, QueryProfileService.swift:39-55, QueryEnhancementService.swift:44-57, RAGService+QueryPreparation.swift:287-289, RAGService+QueryRetrieval.swift:304-313, read 2026-10-20]`

In Standard the search keeps at least 30 passages, and more in a larger library: 50 from 1,000 passages and 200 from 20,000. It keeps 50 or more when the answer may go to Private Cloud Compute. Two caps follow. A trivial question that isn't sized for the cloud is held to 15. The device's own cap is 10 for a question of three words or fewer without a question mark, 50 for a complex one and 250 for any other. Under critical memory pressure the cap is 125 (10 for the short ones), and on a critically hot device it's 10. If the first search comes back thin, Standard searches again with other settings. From 5.9.1, Deep Think and Maximum also search once more, wider, before they say the documents don't have the answer. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryPreparation.swift:120-165, AdaptivePipelineOptimizer.swift:114-300, 350-425, 634-662, RAGService+QueryRetrieval.swift (runRetrievalCascade, retryWithCleanKeywordQuery) at v5.9.0, read 2026-12-24]`

Deep Think's searches take 15 passages per phrasing and fuse them to 20, and Maximum's one big search takes 50, plus 20 for each rewording (section 07). `[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator+Retrieval.swift:1075-1144, AgenticOrchestrator+MultiChain.swift:17-72, read 2026-10-20]`

**Why rankings and not scores.** BM25 scores and cosine similarities have no fixed relation to each other, so adding them together would need tuning for each library. Rankings don't.

#### Step 3.5. Boost cards whose section fits the question

> **In plain words**
>
> A card whose section heading matches the question moves up. For a maintenance question, a card from a chapter called "Maintenance Schedule" is a better bet than one from the warranty terms.

**How.** A section boost is applied to the merged results before reranking. The per-stage retrieval measurements in section 08 call this stage `boosted`.

### Phase C · Decide what survives

#### Step 4. Re-sort with a slower, better reader

> **In plain words**
>
> A slower reader now looks at the question and each candidate card *side by side* and re-sorts them. Reading the question against every card in the library this way would take too long. So a fast, rough search picks around a hundred cards, up to 250 in a big library, and the slow reader sorts those.

**How.** A bundled Core ML cross-encoder rescores the merged candidates. It reads the smaller of the candidate count and max(100, min(250, topK × 5)), and Standard hands it about three times its search depth. Since 5.8 the Compute Profile moves those limits: 100 and 250 in Efficiency and Balanced, 125 and 325 in Performance, 150 and 400 in Full Power. If the model isn't available, the app falls back to rules based on keywords and how close together they are. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGEngine.swift (rerank, activeDepth.rerankFloor and rerankCeiling), RAGService+QueryRetrieval.swift:306, 327, 602 at v5.9.0, read 2026-12-24]`

**Why.** The embedder reads the question and the chunk separately and never sees them together. A cross-encoder reads the pair, which is more accurate and too slow for a whole library. That's why the app retrieves first and reranks second.

#### Step 4.3. Discard the weak candidates

> **In plain words**
>
> A poor card on the desk is worse than an empty space, because the app may use it and cite it, and then there's a real-looking source that doesn't support the answer.

**How.** Candidates below a safety margin are dropped.

#### Step 4.4. Spread across sources

> **In plain words**
>
> One document shouldn't fill the desk. If a question spans three files and every place went to file one, the answer is incomplete and doesn't look it.

**How.** Spread across documents is enforced separately from the de-duplication below, because two chunks from different documents can still be close in meaning.

#### Step 4.5. Remove near-duplicates

> **In plain words**
>
> The best-scoring cards are often copies of the same paragraph, because what made one score well made its neighbors score well too. So each new card has to be relevant *and* say something the chosen ones don't.

**How.** Maximal Marginal Relevance (MMR) scores relevance to the question minus similarity to what's already chosen. The balance between them, λ, is the library's own setting: 0.6 in the default preset, 0.8 in High Accuracy, and 0.5 in Exploratory and Technical Manual. Standard raises it to at least 0.85 for a procedure. MMR keeps the whole search depth (step 3, usually 30 or more), and packing decides how many reach the model. Through 5.6 this step changed nothing, because the store hands passages back without their vectors and MMR found every pair 0 alike. 5.7 loads the stored vectors first. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryRetrieval.swift:906-949, RAGService+ToolHandler.swift:337-348, RAGService+IndexHealth.swift:308-314, KnowledgeContainer.swift:262-305, read 2026-10-20; λ again at v5.9.0 (KnowledgeContainer.swift:250-302, RAGService+QueryRetrieval.swift:1006), 2026-12-24]`

### Phase D · Arrange the desk

> **In plain words**
>
> What's left goes on the desk. The desk is small, so how it's arranged changes the answer.

#### Step 4.6. Bring the neighbouring cards too

> **In plain words**
>
> For every card that survived, the app also takes the couple of cards on either side. Small cards are good for *finding* things and bad for *reading*. The card that matched often starts mid-argument, and the sentence that limits it ("...but only on models before 2019") is on the next card.

**How.** Each surviving chunk is expanded with its neighbors from the same page or section: 2, 3 or 5 on each side by mode. The expansion checks the text itself for repeats, so it can't bring duplicates back.

**Why this runs after de-duplication.** Adding neighboring text looks like it undoes the step before. It doesn't, because MMR chooses the main chunks for being different from each other, and the neighbors are added around each one afterwards and never compete for a place.

Since 5.8, a table's summary that lands in the context is swapped for the table itself. `[evidence_level: code_verified, confidence: exact, evidence_source: withTablesForSummaries in RAGService+QueryContext.swift at v5.9.0, read 2026-12-24]`

#### Step 4.6b. Follow cross-references

> **In plain words**
>
> If a card says "see section 7.3," the app fetches section 7.3 as well. Documents point at themselves often, and without this the answer would stop just before the useful part.

**How.** Cross-references in the chosen chunks are resolved and the sections they name are added. In Standard this runs only for lookups and table lookups. Deep Think and Maximum do it for everything they found, before they grade it. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryRetrieval.swift:1056-1077, AgenticOrchestrator.swift:356-377, read 2026-10-20; RAGService+QueryRetrieval.swift:1132-1145 at v5.9.0, 2026-12-24]`

#### Step 4.8. Hunt directly for specification tables

> **In plain words**
>
> The careful reader from step 4 **preferred prose to tables** when I measured it. Shown a paragraph and a table that answered the question equally well, it scored the paragraph about two and a half times higher. That's a problem for dosages, torque specs, prices and legal section numbers, which are usually in tables.
>
> So for those questions the app runs a second, simpler search. It ignores meaning and the careful reader, and looks for cards where the question's distinctive words sit next to numbers, which is what a specification table looks like.

**How.** The code calls this the "Spec Table Sniper". It uses neither vector similarity nor the reranker, and searches all chunks for the question's distinctive keywords near numbers or structured data. It runs in Standard for lookups and table lookups, and in Deep Think's and Maximum's shortcut for exact values (section 07). Since 5.8 the passages it finds go right behind the search's best passage, and Deep Think's own searches no longer run it. On 158 table questions the right passage came first 72.2% of the time with it in those searches and 75.9% without. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryContext.swift:1112-1150, RAGService+ToolHandler.swift:369-376 (the figures are in its comment), RAGService+AgenticQuery.swift (executeAgenticPrecisionLookupIfAvailable) at v5.9.0, read 2026-12-24]`

**Why it exists.** The reranker used through 5.7 scored about 0.78 for prose against about 0.30 for tables. 5.8 replaced it with an IBM Granite model, and I haven't measured the same thing on that one. Reranking helps overall, and this step covers the kind of question where the old one hurt.

#### Step 4.7. Cross out the irrelevant sentences

> **In plain words**
>
> A card can hold four hundred words and only two useful sentences. This step was built to cross out the rest, and **it runs in no mode**.

**How.** The code drops sentences that don't bear on the question from each chunk. It sits in Standard's path, where Standard has it switched off, because losing a detail from an exact-value lookup is the bigger risk there. Deep Think's setting switches it on, but Deep Think leaves that path before this step, and its own searches have no compression step. Maximum has it off. `[evidence_level: code_verified, confidence: exact, evidence_source: usesContextualCompression in RAGQualityMode.swift, RAGService+QueryPipeline.swift:210-231, RAGService+QueryContext.swift:29-195, 1069-1119 (step 4.7), RAGService+ToolHandler.swift:143-521 (performFullRetrievalPipeline), read 2026-10-20]` `[evidence_level: grep_verified, confidence: exact, evidence_source: usesContextualCompression is read only at RAGService+QueryPipeline.swift:253 in Standard's path, besides a logging dictionary and a Settings screen, grep run 2026-10-20 and again at v5.9.0 on 2026-12-24]`

#### Step 4.9. Add a small map

> **In plain words**
>
> At the top of the desk goes a short note: which section each card came from, and which names connect to which.

**How.** Entity paths, section outlines and reference tags are packed under a token budget. It isn't a knowledge graph, and the app doesn't say it is. This runs only for investigate, compare and findings questions. Its budget is 24,000 tokens when the answer may go to Private Cloud Compute, and otherwise three quarters of the device's window, between 1,500 and 6,000 tokens (from 5.7, and 5.6 used 6,000 on every device). `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryContext.swift:241, RAGService+SentenceExtraction.swift:86-98, QueryEnhancementService.swift:126-133 at v5.9.0, read 2026-12-24]`

#### Step 5. Put the best material at both ends

> **In plain words**
>
> The best cards go at the **top and the bottom** of the pile, and the weaker ones in the middle. Language models pay more attention to the start and end of what they're given than to the middle, much as you remember the first and last items of a shopping list.
>
> The app first picks the cards that fit, best first, and then arranges the ones it picked. With three cards or fewer there's nothing to arrange. For a look-up-a-number question the best card goes on top, whole, and the rest of the desk is filled with sentences from other cards that mention what was asked.

**How.** What reaches the model depends on the kind of question:

- **Most questions.** Whole passages are chosen in rank order until the budget is spent. A near-duplicate is skipped, and the next one takes its place. If four or more were chosen, they're placed best first, second best last, and the rest in between, so six passages go in as [1,3,5,6,4,2]. When passages were left out, the app then adds matching sentences from the ones after the last it packed.
- **A lookup.** The passage ranked first goes in whole as [S1], taking up to three fifths of the budget, and sentences from the other candidates that match the question fill the rest. If the context has to be packed again for the device (below), it goes through whole-passage packing like any other question.
- **A procedure** keeps document order.
- **Deep Think and Maximum** place the results of each search the same way since 5.8.

`[evidence_level: code_verified, confidence: exact, evidence_source: git show fa80e71 (2026-10-21, in v5.7.0: choose first, then place); RAGEngine.swift:496-501 (no reorder before the budget), 620-622 (a near-duplicate is skipped and the loop goes on), 683-691 (placement when packed.count >= 4), 785-804 (applyLostInMiddleReordering); RAGService+QueryContext.swift:1290-1291 (off for a procedure), RAGService+SentenceExtraction.swift:656-662 (candidatesPastThePacked) and RAGService+QueryContext.swift:532 (the rescue reads it), read 2026-10-27 at 1e4a718; RAGService+SentenceExtraction.swift:164 (three fifths), RAGService+ToolHandler.swift:472-480 (Deep Think's placement) at v5.9.0, 2026-12-24]`

**How big the desk is.** In a 4,096-token window Standard leaves about 3,190 tokens for passages. At the 1.4 characters a token the app allows for, that's about 4,470 characters, or about three passages, trimmed at a sentence end where needed so that at least three fit. An 8,192-token window leaves more than twice that, up to a cap of 10,000 characters. On the default Hybrid route with a network, Standard first sizes the context for Private Cloud Compute: a 32,768-token window at 2.5 characters a token, and at most 45,000 characters. If the plan then keeps the answer on the device, the app packs again to what the device's window has left (section 05). `[evidence_level: artifact_derived, confidence: high, evidence_source: the 3,190-token figure is a device log line (Context budget: base=4096 ... available=3190, 2026-10-16) quoted in the comment at RAGService+SentenceExtraction.swift:90-92, not re-measured here]` `[evidence_level: code_verified, confidence: exact, evidence_source: computeContextCharBudget in RAGService+QueryContext.swift:1233-1290 (the budget and its caps) at v5.9.0, read 2026-12-24; RAGService+QueryRetrieval.swift:163-231 (the repack), read 2026-10-20]`

**Why the order is set last.** Placement comes after every decision about what goes in, because adding or removing a chunk afterwards would undo it.

#### Step 5.9. Assemble summaries directly for overview questions

> **In plain words**
>
> For "summarise this," this step would build the answer from the documents' own sentences and skip the model. **It can't run.** A summarize question always goes to the model.

**How.** Its condition asks for a summarize question that is also extractive-first, and only lookups and table lookups are extractive-first. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryExits.swift:432-437, QueryEnhancementService.swift:116-123, read 2026-10-20; the condition again at v5.9.0, 2026-12-24]`

#### Step 5.10. Extractive answers: built, then switched off

> **In plain words**
>
> There used to be a shortcut here. For a plain "what's the number" question, the app copied the number straight out of the table and didn't ask the model. At this step it's **turned off**, because it guessed wrong too often. Asked for a fuel tank's capacity, it once answered "three-quarters" because that phrase sat near the right words.
>
> **The same shortcut still runs at other points.** For a question that asks for a value, Deep Think and Maximum try it before the model does anything, and in Standard it can replace the model's answer afterwards. On 2026-09-25 it answered a question about a lease's notice period with "1 lb" from an air fryer manual. Since 5.8 the on-device model is asked first whether the value answers the question, and one that doesn't is set aside.

**Status.** Step 5.10's own code path is commented out. The recorded reason is that it returned "three-quarters" for a fuel-tank-capacity question, and skipped the model whenever it fired. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryPipeline.swift:592 at v5.9.0, read 2026-12-24]`

**Where it still runs.** The same extractor, `RAGService.highPrecisionLookupOverrideAnswer`, answers in five places:

- Deep Think and Maximum call it twice before their run starts: once on the specification-table search's passages, and once after a full search. A value it locks is returned as the answer.
- After a Deep Think or Maximum run, a locked value replaces the answer the run wrote.
- In Standard, for a lookup or a question that asks for a precise value, it replaces the model's answer unless that answer already states the value (from 5.7).
- The reliability fallback uses it when generation fails (section 05).

A value locks at a score of 0.82, or 0.90 when an extractive attempt is forced. A locked answer skips the source-only check. The scoring rules, and what an 18-question probe found about them, are in [Docs/RETRIEVAL_PIPELINE.md](RETRIEVAL_PIPELINE.md) item 22. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+AgenticQuery.swift:251, 280, 757, RAGService+QueryAnswer.swift:210, RAGService+Generation.swift:100, RAGService+AnswerFinishing.swift:452, EvidenceScoringPolicyService.swift:82-84, read 2026-10-20]` `[evidence_level: code_verified, confidence: exact, evidence_source: the judge's calls on an extracted value: RAGService+AgenticQuery.swift:167, 824, RAGService+QueryPipeline.swift:996, RAGService+Generation.swift:127 at v5.9.0, read 2026-12-24; the 2026-09-25 device incident]`

### Phase E · Write it, then check it

#### Step 6. Generate the answer

> **In plain words**
>
> The model writes the answer from what's on the desk. The desk is shared by everything: the instructions, any tools the model may use, your pages, and the answer as it's written. A list of tools costs about 1,000 tokens, a quarter of a 4,096-token window, so the app leaves it out once it has fetched the pages.
>
> Then the app asks the model one more thing: does this answer the question? In Standard, if it doesn't, the answer is written again once.

**How.** Before this call the app picks the route: on the device, Private Cloud Compute, or a refusal (section 05). With reliability mode on, its default, a Standard question the plan would refuse gets the reliability fallback, which answers from the same passages (section 05, rung 1). `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryExits.swift:433-452, 633-661, 893-948; SettingsStore.swift:534-535, read 2026-10-27 at 55fea8e]`

The packed prompt goes into an Apple `LanguageModelSession`, within the window the device reports. The answer streams into the chat as it's written, through structured generation when the estimate fits 3,600 tokens and as a plain stream otherwise. So it's on screen before step 7.5 runs. In Deep Think and Maximum no call is ever given tools. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryContext.swift:1120-1141, RAGService+QueryRetrieval.swift:109-274 (route plan), RAGService+Generation.swift:1490-1532 (structured generation), FoundationModelStructuredGenerator.swift:117-158, ChatScreen+Sending.swift:435, RAGService+Agentic.swift:137-165, read 2026-10-20]`

**Temperature** sets how much the model varies its wording. Standard never goes above 0.4. It goes to 0.2 or lower when the search came back weak and the prompt puts the evidence first, and for a library set to High Precision. In Deep Think and Maximum each step has its own value when it sets one, otherwise the question's adaptive profile, otherwise 0.5. Maximum's own loop uses 0.7 for sessions 1 to 3, 0.5 for sessions 4 to 8, and 0.3 after that. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryAnswer.swift:634-645 at v5.9.0, read 2026-12-24; RAGService+Agentic.swift:137-165, read 2026-10-20; AgenticOrchestrator+Maximum.swift:876-884, read 2026-10-27 at 1e4a718]`

**Does it answer the question?** Since 5.8, in every mode, the on-device model reads the finished answer and says whether it gives all, part or none of what was asked. In Standard, an answer that doesn't give all of it is written again once, at a temperature of 0.2 or lower, and the second version is kept only if the model judges it better. Deep Think and Maximum keep the answer and add a warning. The verdict also goes into the badge: "none" reads Unverified, and "part" adds a warning without changing the badge. A headline number that no passage states is taken off the front of a Standard answer. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+AnswerResponsiveness.swift (judgeResponsiveness, ensureAnswerResponds), RAGService+AgenticQuery.swift:921-933, VerificationOutcome.swift (from(gatingDecision:)), RAGService+AnswerHeadline.swift, RAGService+QueryPipeline.swift:975-983 at v5.9.0, read 2026-12-24]`

#### Step 6.5 / 7. Tidy up and score it

> **In plain words**
>
> Small models write broken bullet lists often enough that the app repairs the formatting itself. Then it gives the answer a confidence score.

**How.** Markdown is normalized, list indentation is repaired and the output's structure is enforced. The score at step 7 reads the retrieval and not the answer: the top passage's reranked score, how many passages there are, and how many sources. That's the confidence the answer carries, and it changes only when the source-only check runs. The extracted value of step 5.10 also takes its place here.

When an answer needs citations and has none, Standard attaches them by matching its text to the passages the model was given (5.8), with no model call. Only an answer that wasn't streamed, with reliability mode off, is sent back to the model once instead. A malformed answer is cleaned up by rule first, and gets one repair call if that isn't enough. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryAnswer.swift:62-200 at v5.9.0, read 2026-12-24]` `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryAnswer.swift:207-282, 347-407, 924, RAGEngine.swift:802-836 (assessResponseQuality), read 2026-10-20]`

#### Step 7.5. Run the nine checks

> **In plain words**
>
> Nine separate checks read the finished answer and the pages on the desk. By then you've usually watched the answer being written. The checks run once and put a label on it. Only in Standard, and only when they score badly enough, does the app take the answer back and refuse.

**How.** The nine gates are fixed rules and always run on the device. Section 04 describes each one. They run once, after generation, and a failed gate never sends the answer back to be written again. Through 5.9 they also decided which claims Standard's Fact Check list kept. From 5.9.1 the list keeps them all, each with its verdict (`StructuredAnswer.sanitizeForVerification`). `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryPipeline.swift:934-960 (step 7.5), RAGService+QueryAnswer.swift:852-860, StructuredAnswer.swift:979-1047, ChatScreen+Sending.swift:435, read 2026-10-20]`

#### Step 8 / 8.1. Package it and calibrate the confidence

> **In plain words**
>
> The answer is bundled with its citations. The app also converts its raw score into a chance of being right, because a raw score of "0.8" doesn't mean "right 80% of the time." That converted figure appears only as a step in the thinking timeline. The confidence shown with the answer is still the raw score from step 7.

**How.** The answer, the citation index map and the evidence record are assembled. Platt scaling then maps the raw score to a probability, which goes into the log and the thinking timeline, and the response is built with step 7's score. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryAnswer.swift:751-778 (step 8.1), 851, 924, read 2026-10-20; calibrateConfidenceAndLogCompletion at v5.9.0, 2026-12-24]`

### Phase F · Show it

#### Step 9 / 10. Render with tappable sources

> **In plain words**
>
> The answer appears with citations. Each one points to the card its claim came from, with the page and a short quote, and not to an exact sentence.

**How.** Timings, tokens, cache hits and the device's temperature state are recorded. The answer is drawn with citations you can tap, and each resolves to a source chunk and its page. No citation carries byte or character offsets.

Two waits keep the on-device model free for the answer, because it serves one request at a time. Background jobs (suggested questions, document overviews and tags, image descriptions, the Atlas's cluster names and analysis) wait while an answer runs. And when iOS refuses a model call because the app is in the background, the answer pauses at that step and goes on when you open the app, without using up its retries. `[evidence_level: code_verified, confidence: high, evidence_source: AnswerModelPriority.swift:27-39 (waitWhileAnswering), RAGService+ImportEnrichment.swift:262-286 (waitWhileAppIsInBackground), RAGService+Generation.swift:1671, RAGService+Generation.swift:1785, RAGService+Agentic.swift:121, read 2026-11-04]`

## 04. The nine checks

*The nine checks run on the device, by fixed rules, even when the writing happened on Private Cloud Compute. They run once, on the finished answer, after it has streamed into the chat.*

> **In plain words**
>
> The nine checks ask: *did the search find anything good enough? does each claim trace back to a page? do the numbers match? do the pages contradict each other? does the answer resemble what the pages say? was an abbreviation expanded the way the pages expand it? is the answer repeating itself? did it cover the whole question? are the pages about the right subject?*
>
> Not every check reads the answer. Some look at how well the search went, or at the pages alone. A failed check doesn't usually mean a refusal. In Standard the app refuses only when the checks score badly overall, and otherwise shows the answer marked Unverified. In Deep Think and Maximum the checks only label the answer. A separate source-only check, run on look-up questions, can still rewrite or refuse an answer after it's written.

### Which answers they run on

- **Standard:** every answer with passages behind it. If any check fails, the answer is refused only when reliability mode is off (it's on by default) or when the average of the checks' scores falls below the bar: 0.50, or 0.25 for a lookup. Otherwise it's shown with the checks it failed, and its badge reads Unverified. The text stays as written. Through 5.9 the Fact Check list under it left out every claim Gate B marked unsupported, so "2 Verified" could stand under an answer with three claims. From 5.9.1 those claims are listed too, as not found in your documents, and Information Gaps doesn't name them a second time. With reliability mode off, an answer whose claims were all unsupported is shown as a refusal.
- **Deep Think and Maximum:** from 5.7 the nine checks run once at the end as a label, and never refuse or rewrite the answer. In 5.6 they didn't run on these answers. Since 5.8 each claim in the Fact Check list is also checked on its own after the answer is final, so the list shows a verdict per claim. With no claim supported, the badge reads Partially Verified or Unverified and not Verified, as in Standard.
- **The shortcut for exact values** (section 07) returns a value without the nine checks. It reads Not Checked. Since 5.8 a value the model says doesn't answer the question is set aside, and the full run goes ahead.

`[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryPipeline.swift:934-960 (step 7.5), RAGService+QueryAnswer.swift:347-407, RAGService+AgenticQuery.swift:775-825, RAGService+Generation.swift:974-1027 (verifyAgenticAnswer), RAGService+AnswerFinishing.swift:422-554 (sourceOnlyOutcomeIfNeeded), 1043-1060 (resolvedDisplayResponse), StructuredAnswer.swift:979-1047 (sanitizeForVerification), GroundedAnswerView.swift:71-99, ConfidencePolicyService.swift:48-54, SettingsStore.swift:534-535, SourceOnlyAnswerService.swift:361-441, VerificationOutcome.swift:33-60, MessageBubbleV2.swift:715-745, read 2026-10-20]` `[evidence_level: test_verified, confidence: high, evidence_source: RAGService+Generation.swift factCheckedAgenticAnswer, AgenticFactCheckTests]`

**The badge.** Since 5.8 two rules refine it. When Gate E is the only gate that failed and Fact Check supported at least one claim, the badge reads Partially Verified. When a gate couldn't judge the answer, it reads Partially Verified even if the rest passed. `[evidence_level: code_verified, confidence: exact, evidence_source: VerificationOutcome.swift (from(gatingDecision:claims:), groundingOutcome) at v5.9.0, read 2026-12-24]`

### The source-only check

This is a separate check, and it runs only for lookups and table lookups. Two more on-device model sessions draft and rate claims from the passages alone, and the result can replace the answer. It keeps the answer when the rated fidelity is under 0.72, when no claim is supported, or when it read less than 85% of the answer. It can also refuse, but only when the question asks for a precise value or a state.

- In Standard it runs only when the nine checks failed. In Deep Think and Maximum it runs after the answer is written. If it replaces the answer, the nine checks are skipped, and if it keeps the answer, they run and label it.
- It doesn't run on a value the extractor locked, or when you've ended the answer early.
- Since 5.8 it's skipped when it could only keep the answer, because the answer is too long for its token budget: under 85% of it would be read, and the question isn't one it could refuse. On my iPhone on 2026-11-04 one such check ran 46.6 s at 17% coverage and changed nothing. It was 1 of the 3 checks in those traces, and the other two ended in under half a second.
- Since 5.9, when it finds none of the answer's claims in the passages and keeps the answer, the badge reads Unverified and the claims are named.

`[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+AnswerFinishing.swift:439-658 (sourceOnlyOutcomeIfNeeded, sourceOnlyVerdict), RAGService+QueryAnswer.swift:389-460 (applySourceOnlyCheck), RAGService+AgenticQuery.swift (the run's source-only and gate order, source_only_unsupported) at v5.9.0, read 2026-12-24; SourceOnlyAnswerService.candidateCoverageBeforeModel, SourceOnlyVerdictTests]` `[evidence_level: code_verified + measured, confidence: exact, evidence_source: ~/Library/Developer/OpenIntelligence-evidence/2026-11-04_141602]`

### What each check looks at

| Check | Name | What it verifies |
|---|---|---|
| `A` | Retrieval Confidence | The top passage's score reaches a threshold. It reads the retrieval scores and not the answer. The margin over the runner-up is worked out and written into the details, and doesn't decide anything. |
| `B` | Evidence Coverage | How much of the answer the passages support, claim by claim. A supported claim counts 1 and a partly supported one 0.5, and the weighted share has to reach 0.40. When Standard writes with structured generation, the bar is 0.55 and at least 80% of the claims must carry a citation. Headings and claims worded as questions don't count. An answer with no claim left to check passes. |
| `C` | Numeric Sanity | At least 70% of the numbers in the answer appear in the sources. It reads every retrieved candidate and not only the packed ones, so a right number that lost its place on the desk isn't flagged. Years don't count against it. From 5.7 Apple's data detector also reads amounts, dates and measurements, and an amount the sources state only in another currency, another day of a month they give, or a value they state only with other units fails it. Since 5.8 a value the sources give only for another table row counts as missing. |
| `D` | Contradiction Sweep | Whether passages contradict each other by negation. It flags two passages that share seven or more longer words near "not", "never", "no longer", "unlike", "instead of", "rather than" or "contrary to" in one of them and not the other, and fails at three or more flags. It doesn't compare numbers or read the answer. |
| `E` | Semantic Grounding | How close the answer is in meaning to the passages. The answer has to be at least 0.80 as close to its best passage as the question is, above a floor of 0.25. For a question that names a section, such as "methods", and for a lookup in Deep Think and Maximum, the passages also have to contain the question's main words. When Gate B supports every claim, the claims decide instead of the ratio. It's skipped when the passages' stored vectors can't be loaded. |
| `F` | Quote Faithfulness | Whether the answer expands an abbreviation the way the passages do. It takes the definitions stored with the passages, finds "some words (ABC)" in the answer, and compares the two expansions. When two documents define the same abbreviation differently, the first definition is the one it uses. They agree when the words they share (longer than two letters) are at least half of all the words the two use. It fails only when fewer than half of the expansions agree, and passes when there's nothing to compare. It doesn't compare quoted text. |
| `G` | Generation Quality | Whether the answer repeats itself. On an answer of 25 words or more it measures word-pair variety, the share of distinct words, and the most repeated three-word run, and fails when those penalties reach 0.20. It reads the answer alone. |
| `H` | Answer Completeness | Whether the answer covers the question: evidence from at least two sections for a multi-hop question, both sides named for a comparison, and more than a few words when a list was asked for. Only the first of these fails it by itself. It needs the question's type, which Standard doesn't pass it, so in Standard it always passes. Deep Think and Maximum pass the type (from 5.7). |
| `I` | Domain Isolation | Whether the passages are about the right subject, for a question that reads as lab science: two or more of its study-domain keywords as whole words (from 5.7). It reads the question and the passages, not the answer. It fails the answer and removes no passage, and mixed study domains don't fail it when every passage comes from one document. |

`[evidence_level: code_verified, confidence: exact, evidence_source: VerificationGateService.swift (verify, runGateB to runGateI, detectContradictions, semanticGroundingFloor) at v5.9.0, read 2026-12-24]` `[evidence_level: code_verified+grep_verified, confidence: exact, evidence_source: VerificationGateService.swift:294-319 (runGateA; the margin is "info only" at 311), 279-288 (checkRetrievalConfidence; git grep finds no caller, and muMargin is applied only at 285), 333-359 (headings and question-like claims dropped), 361-371 (no claims: passed), RAGService+QueryAnswer.swift:330-340 (Standard passes structuredClaims) and RAGService+Generation.swift:1002-1011 (Deep Think and Maximum do not), read 2026-10-27 at 1e4a718]` `[evidence_level: code_verified, confidence: exact, evidence_source: VerificationGateService.swift:740-746, :774-880 (Gate F), read 2026-11-04]` `[evidence_level: code_verified, confidence: exact, evidence_source: VerificationGateService.swift:513-536 (runGateD reads the passages only), 996-1051 (runGateH, passed at confidence 0.55 or more), 1053-1071 (runGateI), DomainIsolationService.swift:141-146, read 2026-10-28 at a7276983]`

So B, C, E and F compare the answer with the passages. A reads retrieval scores, D compares passages with each other, G reads the answer alone, H does nothing in Standard, and I acts only on lab-science questions.

### When a check fails

The refusal bar is 0.50 in Standard, and half that for a lookup, never under 0.25. The code also holds 0.60 for Deep Think and 0.80 for Maximum, but they refuse nothing, because Deep Think and Maximum answers are labeled and never refused.

The gates tighten with the mode. The retrieval threshold is 0.40, or 0.55 for a sensitive question. It rises by 0.05 in Deep Think and 0.10 in Maximum. Gate E's 0.80 and 0.25 are the same in every mode.

Gates A, C and E are marked critical. A critical failure sets `shouldAbstain`, which only adds a line to the answer's notes on missing evidence. The decision to refuse is Standard's rule above. `[evidence_level: code_verified, confidence: exact, evidence_source: VerificationGateService.swift:159-276, ConfidencePolicyService.swift:22-58, RAGService+QueryAnswer.swift:283-346, RAGService+QueryExits.swift:579-668, StructuredAnswer.swift:974-976, read 2026-10-20; the thresholds again at v5.9.0, 2026-12-24]`

### Standard's reliability fallback

Reliability mode is on by default. With it on, `buildReliabilityFallbackResponse` writes the answer when Standard's path fails after the search has found passages, when the plan would refuse (section 05, rung 1), or when the model returns an empty answer. The refusal rule above doesn't apply to it. It shows one of these:

- **An extracted value**, when one locks and the model judges that it answers the question. The nine checks don't run, so it reads Not Checked.
- **Otherwise a second on-device answer** over up to 6 of the passages, at most 3,600 characters, with Private Cloud Compute off. The nine checks run on it once, and only when some passage scores above 0. If A, B, C, E or F fails, up to 6 excerpts replace it, under "Here are the most relevant excerpts from your documents", and read Not Checked. Otherwise the model's answer is shown and reads Partially Verified, whether or not D, G, H or I failed, and also when the checks were skipped.
- **If that call fails**, the same excerpts.

When the plan refused, the scores decide which. It refuses only when every passage scores under 0.20, the fallback keeps those scores, and Gate A's bar in Standard is 0.40. So you get the extracted value when one locks, the model's answer marked Partially Verified when no passage scores above 0, and excerpts marked Not Checked in every other case. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryPipeline.swift:302, RAGService+QueryRetrieval.swift:482, RAGService+QueryContext.swift:1339 (the fallback's passages), RAGService+QueryExits.swift:547-578 (empty answer), RAGService+QueryPipeline.swift:994-995 and RAGService+QueryExits.swift:893-948 (the catch and reliabilityModeEnabled), RAGService+Generation.swift:86-136 (extracted value, reliability_extractive_override), 138-161 (6 passages, 3,600 characters, device only), 171-249 (checks only with a score above 0), 258-274 (the five gates that bring excerpts), 276-309 (reliability_fallback), 311-386 (excerpts, excerpts_only), RAGService+AnswerFinishing.swift:1008-1039 (buildExtractiveChunks keeps each score); VerificationOutcome.swift:33-60 (reliability_fallback reads partial, excerpts_only and reliability_extractive_override read notChecked); VerificationGateService.swift:95-97 (0.40 and 0.55), 180 and 294-319 (Gate A); ConfidencePolicyService.swift:28-30, 41 (Standard adds nothing); ModelExecutionPlan.swift:104-106; SettingsStore.swift:534-535; read 2026-10-27, and buildReliabilityFallbackResponse again at v5.9.0, 2026-12-24]`

> **When the checks are too strict**
>
> The checks sometimes mark down an answer that's right and fully supported. In one measured case the verifier lowered its confidence because the answer didn't give a date and a name that the documents never contained and the question never asked for. I'd rather the app claim too little than too much, and I'm still tuning how strict the checks are.

## 05. Where your data goes

*Reading, indexing, searching and checking all happen on your device. Apple's Private Cloud Compute can write the answer, and only with your permission. If you pick it in the model picker, Deep Think's and Maximum's reading can go there too.*

In Standard that's the one call that writes the answer. In Deep Think and Maximum it's the steps that write an answer, unless you pick Private Cloud Compute in the model picker, when their reading sessions can go too. The app asks once per question until you choose Always Allow or Deny, and it remembers either one. Allow without asking in Settings does the same as Always Allow. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+Agentic.swift:137-220, RAGService+StandardRetrieval.swift:873-927, read 2026-10-20]`

Private Cloud Compute arrived in 5.2 on 2026-09-10. It needs iOS 27, iPadOS 27 or macOS 27, and a build made with Xcode 27. In every release up to 5.1 all answers ran on the device, because those builds were made with Xcode 26.6, which doesn't have the iOS 27 SDK.

> **In plain words**
>
> Some questions need more room than the phone has. Apple runs a larger service for that, and using it means some of your text leaves your device.
>
> The app finds your pages first, works out a cut-down bundle it would need to send, and only then asks. The request shows the bundle's size and not its text: Show Details lists how many passages and characters would go, the payload's size, and why the cloud is needed. If you say no, the answer is written on your device.
>
> A new install starts on Hybrid, with Private Cloud Compute set to Ask when needed. So it asks once per question until you choose Always Allow or Deny, and it remembers either one. After Always Allow, or with Allow without asking chosen in Settings, it sends without asking. After Deny, answers stay on the device until you change the setting.
>
> The checking never leaves. Even when the writing happens on Apple's servers, the nine checks run here.

`[evidence_level: code_verified, confidence: exact, evidence_source: CloudConsentPromptView.swift:170-197, SettingsStore.swift:50, RAGService+StandardRetrieval.swift:873-927, read 2026-10-20; the consent sheet's rows again at v5.9.0, 2026-12-24]`

### Routing after retrieval, not before

Chat has three settings: On-Device, Hybrid and Private Cloud Compute (shown as PCC in the model picker). On Hybrid the app doesn't decide up front. It searches your library on the device first, and then picks a route from what it found, your permission, whether the service is available, your remaining quota, the network, whether the app is in the foreground, and the token budgets.

A new install starts on Hybrid (stored as Automatic). The separate Private Cloud Compute permission starts at Ask when needed, and its other choices are Never use and Allow without asking. Through 5.6 the last one was named "Allow for Deep Think and Maximum", although it allows every mode. When you send a question, the chat turns Hybrid into "prefer cloud" with Private Cloud Compute allowed. `[evidence_level: code_verified, confidence: exact, evidence_source: SettingsStore.swift:50, 453-461, LLMModel.swift:215-231, 246-268, ChatScreen+Sending.swift:321-334, read 2026-10-20; LLMModel.swift again at v5.9.0, 2026-12-24]`

There are two reasons for that order. The app can't know whether a question needs more room until it has seen the evidence, so routing on the question alone would be a guess. And it can't cut a payload down before it knows what's in it, so consent asked earlier would be consent to something nobody had seen.

### The decision, in the order it is actually made

The planner goes down this list, and the first condition that matches wins.

| # | Condition | Result |
|---|---|---|
| 1 | The evidence isn't sufficient: no passages, or every one scores under 0.20 | **Abstain.** Private Cloud Compute is prohibited |
| 2 | In Chat, you selected On-Device | On the device. No further conditions are consulted |
| 3 | You selected Private Cloud Compute | Cloud only if permission, entitlement, availability, quota and network all hold, and the app is in the foreground or already has consent. Otherwise on the device, with the reason recorded |
| 4 | The answer is an exact value and nothing contradicts it | Deterministic, on the device. The app never reaches this one (below) |
| 5 | Your settings don't allow the cloud | On the device |
| 6 | Otherwise (Hybrid) | Cloud only if the payload fits *and* either the evidence is too big for the device's window or, outside Standard, the question needs more than one document put together. Otherwise on the device |

`[evidence_level: code_verified, confidence: exact, evidence_source: makePlan in ModelExecutionPlanner.swift:24-135, ModelExecutionPlan.swift (isSufficient) at v5.9.0, read 2026-12-24]`

Two results of rule 6 are easy to get wrong. **Standard never goes to the cloud because a question is hard.** It goes only when the evidence doesn't fit on the device. And the cut-down payload has to fit the cloud's budget too, so a question too large for both stays on the device.

**Rule 1, what you see.** In Deep Think and Maximum the app shows a fixed refusal ("I couldn't find enough supporting evidence in this library to answer that reliably") and doesn't call the model. In Standard the abstain is raised as an error, and with reliability mode on, its default, the reliability fallback answers from the same passages. That's an extracted value when one locks, and otherwise a second on-device call told "Answer using any available excerpts. If evidence is thin, say so", which the nine checks then keep or replace with excerpts (section 04 has the outcomes). With reliability mode off the chat shows "I couldn't work out how to answer that from what your documents returned. Try rephrasing." Either way nothing goes to the cloud. In Standard this can only happen when every passage packed for the answer scores under 0.20 and the question has already passed the relevance gate. I haven't measured how often it does. `[evidence_level: code_verified+grep_verified, confidence: exact, evidence_source: ModelExecutionPlanner.swift:37-40; ModelExecutionPlan.swift:104-106; RAGService+QueryPipeline.swift:546-549 and RAGService+QueryExits.swift:377-430 (relevance gate), RAGService+QueryPipeline.swift:627-630 and RAGService+QueryRetrieval.swift:109-125 (Standard plans over the packed passages), RAGService+Generation.swift:1169 (the top score is their maximum), RAGService+QueryRetrieval.swift:233-252 (abstain thrown as routingAbstained), RAGService+QueryPipeline.swift:304 and 994-995 (the do and catch around Standard's path), RAGService+QueryExits.swift:903-911 (reliability mode sends it to buildReliabilityFallbackResponse), 946 (otherwise rethrown), RAGService+Generation.swift:153-161 (device only, PCC off, the prompt); ChatScreen+Streaming.swift:307-310 (the chat's text); SettingsStore.swift:534-535 (reliability on by default); RAGService+Agentic.swift:327-362 (Deep Think's and Maximum's refusal); git grep for routingAbstained over Swift finds only RAGService+QueryRetrieval.swift:252, RAGServiceError in RAGService+Device.swift (the case and its text) and ChatScreen+Streaming.swift:307; read 2026-10-27, nothing built or run]`

**Rule 4 is never reached.** It applies only when the evidence says `requiresExactExtraction`, and the one place the app builds that evidence, `makePostRetrievalModelPlan`, always passes `false`. Every planned call in every mode goes through that function. The value path that does skip the model is Deep Think's and Maximum's shortcut (section 07), besides the reliability fallback. `[evidence_level: code_verified+grep_verified, confidence: exact, evidence_source: ModelExecutionPlanner.swift:45 (rung 3) and 69-72 (rung 4); RAGService+Generation.swift:1178-1188 (the only PostRetrievalEvidence built in app code, requiresExactExtraction: false at 1186), 1259 and 1298 (the only makePlan calls, both in that function), RAGService+QueryRetrieval.swift:122 (Standard's call), RAGService+Agentic.swift:248 (generateWithProperConsent's call); ModelExecutionPlannerTests.swift:217-229 (testCloudOnlyOverridesAutomaticExactExtractionShortcut); git grep over Swift: requiresExactExtraction otherwise only at ModelExecutionPlan.swift:101 and ModelExecutionPlannerTests.swift:56, 64, and no test names .deterministic, read 2026-10-27 at 1e4a718]`

### When each mode can reach Private Cloud Compute

- **When it's decided.** After retrieval, for each model call. Standard plans once, just before it writes its answer. Deep Think and Maximum plan inside every call made through their consent path (`generateWithProperConsent`). Their helper calls run on a fresh on-device session, which never plans and never leaves the device.
- **Standard.** On Hybrid with a network, and with permission not refused, Standard prepares its first context for the cloud: 50 or more candidates and a 32,768-token window at 2.5 characters a token, at most 45,000 characters. If that doesn't fit what the device's window leaves (step 5), rule 6 picks Private Cloud Compute when it's usable, and the request asks first. "Usable" means supported, entitled, available and within quota. Otherwise, or if you say no, the context is packed again to fit the device.
- **Deep Think and Maximum.** Every reading session, research decision and running answer is pinned to the device. The helper calls (search phrasings, the relevance check, title routing) always run on a separate on-device session. Only the calls that write an answer can be planned to Private Cloud Compute: Deep Think's synthesis, Maximum's final synthesis and refinement, the exhaustive synthesis, the single synthesis of a moderate or low stack, the decomposed pipeline's synthesis, research's closing synthesis when its rounds run out, and the synthesis that follows a failed self-critique when no search was made. There, an answer that draws on more than one document qualifies by itself, except for the last two in that list, which can go only when they don't fit on the device. With Private Cloud Compute picked in the model picker, the pin is lifted and the sessions can go too, each behind the same permission.
- **On the device instead.** In the chat, with On-Device picked, offline, in the Simulator, on iOS or macOS 26, with Never use chosen, or when the quota is used up, every call runs on the device. A request you refuse is written on the device too.

`[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryPreparation.swift:141-156, RAGService+QueryPipeline.swift:483-495, RAGService+QueryPipeline.swift:511-527 and RAGService+QueryContext.swift:1142-1205, RAGService+QueryRetrieval.swift:109-274 (route plan), RAGService+Generation.swift:1138-1307 (makePostRetrievalModelPlan), RAGService+StandardRetrieval.swift:873-927 (ensureCloudConsentIfNeeded), QueryRuntimeCoordinator.swift:145-186, ModelExecutionPlanner.swift:24-135, ModelExecutionPlan.swift:146-148, FoundationModelSessionFactory.swift:84-110, RAGService+Agentic.swift:87-132, 137-220, and the unpinned calls at AgenticOrchestrator+Retrieval.swift:404, 476, 1657, AgenticOrchestrator+Research.swift:381, AgenticOrchestrator+ReasoningChain.swift:1175, 1262, AgenticOrchestrator+Maximum.swift:1450, 1500, read 2026-10-20]`

### The shape of the plan itself

Every plan has the same three stages, and only the middle one can change:

| Stage | Target |
|---|---|
| Retrieve | always by rule and on the device |
| Synthesize | the target the planner picked, the only stage that can leave the device |
| Verify | always by rule and on the device |

The fallback of a cloud plan is always the device, and it's marked so that it doesn't try the cloud again. `[evidence_level: code_verified, confidence: exact, evidence_source: ModelExecutionPlanner.swift (stages, fallback, mayRetryPCC: false) at v5.9.0, read 2026-12-24]`

### What the minimized payload actually is

> **In plain words**
>
> It isn't your document, and it isn't every page the app found. The app takes the pages in order of relevance, gives each one an allowance of characters, cuts each to that length, and stops when the budget runs out. It also counts how many pages it left out.

In Standard, chunks are taken in rank order. Each gets at most the total budget divided by the number of chunks (counting no more than eight), and never less than 240 characters. The envelope records its character count and how many chunks were left out. In Deep Think and Maximum the budget is between 800 and 12,000 characters, and a step that has already written its evidence out as text sends that text cut to the budget. Availability and quota are checked again right before the session is created, after you've agreed. `[evidence_level: code_verified, confidence: exact, evidence_source: CloudEvidenceMinimizer in ModelExecutionPlanner.swift:138-176, RAGService+Agentic.swift at v5.9.0, read 2026-12-24; FoundationModelSessionFactory.swift:84-110, read 2026-10-20]`

### Fail-closed capability checks

When the app isn't sure the cloud can be used, it treats it as unusable. In the Simulator, cloud support is reported as missing, with the reason. Without a valid signed entitlement, the quota is *unknown* and not available. Any quota state a later SDK adds that this code doesn't recognize is unknown too, and unknown never allows cloud use.

The on-device window is read from the device. Since 5.8 the app keeps the last real reading, because the system reports 0 while the model is unavailable, as it is for an app in the background. If the cloud's window can't be read, the snapshot is marked partial and not exact. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelCapabilityProvider.swift (LiveFoundationModelCapabilityProvider.snapshot) at v5.9.0, read 2026-12-24]`

### The badge tells you what happened

> **In plain words**
>
> The small badge on a Standard answer records where it ran, not what you asked for. In 5.9 a Deep Think or Maximum answer has one only with On-Device picked. If you chose the cloud, and the cloud was unavailable so your device answered, the badge says so.

Each answer carries an execution receipt with five separate targets: intended, attempted, actual, fallback and completed. The badge is computed from the receipt. So a cloud request served on the device shows as an on-device fallback, and the receipt keeps what you first asked for. On iOS and macOS 26 the app is local-only and never shows a local answer as a cloud one.

## 06. Which AI actually answers

*The app says where a question ran. It names Apple's on-device model in Settings, and it doesn't claim which model served a particular answer.*

> **In plain words**
>
> The AI that writes isn't part of this app. It's Apple's, built into the operating system, and Apple doesn't let an app choose which version it gets. Since iOS 27 and macOS 27 an app can read the model's name, and this one shows it in Settings. On an answer it says "this ran on your device" or "this ran in the cloud," because those are the two things it can check.

- On the device the app uses `SystemLanguageModel.default`. In the cloud it uses `PrivateCloudComputeLanguageModel`, on iOS and macOS 27 or later.
- Apple's public Foundation Models SDK **has no way to choose a model size**. A session takes a default model, a use case (which picks a task and not a size) or an adapter. `SystemLanguageModel.variant` names the model the device has ("AFM 3 Core" or "AFM 3 Core Advanced"), on iOS and macOS 27. Nothing says which one served a particular request. `[evidence_level: code_verified, confidence: exact, evidence_source: SettingsView+List.swift (onDeviceModelName), IntelligenceModeCard.swift, FoundationModelTokenBudget.swift:83-90 at v5.9.0, read 2026-12-24]`
- Apple's published figure for the on-device model is about 3 billion parameters, from its Foundation Models technical report. That's Apple's number about Apple's model.
- The larger on-device model announced at WWDC26 is managed by the operating system. A developer can read its name and can't select it.
- So the app labels routes and doesn't state parameter counts. A script in the Xcode Cloud build checks whether the SDK has started to offer a choice. Until 2026-12-24 a wrong path kept it from running. `[evidence_level: code_verified, confidence: exact, evidence_source: scripts/probe_afm_advanced_canary.sh, called at ci_scripts/ci_post_clone.sh:131, read 2026-12-24]`

The missing size selector was checked on 10 August 2026 by compiling against `iPhoneSimulator27.0.sdk`.

> **Why the context window matters more than the size**
>
> What shapes this app isn't the parameter count but the context window: 4,096 or 8,192 tokens on the devices I've measured (section 00). With a small window the model only sees what the search chose to give it, so a poor search can't be hidden. A larger window would let me remove several stages of this pipeline.

## 07. Thinking in loops

*For harder questions, Deep Think and Maximum do more than one pass. They search several ways first, read what they found across several fresh sessions with notes carried between them, and then write the answer. Deep Think goes back for more only after the reading, when the notes show a gap or the answer reads like a miss. Maximum's one big search comes before its reading.*

> **In plain words**
>
> Standard follows a fixed order: do A, then B, then C, then stop. Deep Think and Maximum make a few choices while they work: how to word the searches, which sections to read first, when they've read enough, and sometimes what to search for next. The model never uses a tool. Every search is run by the app's own code.
>
> Picture the librarian with a hard question. First they search the shelves several ways and come back with one stack of cards. Then they read the stack a few cards at a time, clearing the desk each time and writing notes as they go. When the stack is read, or they're sure enough, they write the answer. They go back to the shelves only if the notes show part of the question still unanswered, or the answer looks like a miss. (Maximum fetches one bigger stack before it starts reading.)

### Which modes loop, and how a question gets in

> **In plain words**
>
> Only Deep Think and Maximum loop. You pick one from the mode menu, or tap Go Deeper under a Standard answer to send that question through the loop. The app never moves a Standard question into the loop by itself.

A new install starts in Standard, which answers in one pass. There are two ways into the loop: the mode menu, and Go Deeper, which asks the last question again with the agentic path forced. Go Deeper keeps the mode the chat is in. So from Standard it runs the loop with Deep Think's settings but without Deep Think's Self-RAG check, which needs the Deep Think mode.

A third way, where the planner moves a Standard question up, is in the code. It's switched off whenever Apple's model service writes the answer, which is the case wherever Apple Intelligence is available. The other model services are a placeholder that refuses every request, and stand-ins for UI tests and Simulator screenshots.

Deep Think and Maximum leave Standard's pipeline before any of its steps run. If a run fails with an error on a question for a precise value, the question is asked again in Standard. `[evidence_level: code_verified, confidence: exact, evidence_source: SettingsStore.swift:616-624, RAGService+QueryPipeline.swift:29-44, QueryRuntimeCoordinator.swift:213-216, AgenticOrchestrator.swift:40-49, QueryRuntimeCoordinator.swift:209-211, RAGService+QueryPipeline.swift:162, RAGService.swift:1018-1048, RAGService+QueryPipeline.swift:210-231, RAGService+AgenticQuery.swift:426-435, 896-911, read 2026-10-20]` `[evidence_level: grep_verified, confidence: exact, evidence_source: the LLMService types are AppleFoundationLLMService, AppleFoundationLLMServiceUnavailable, ScreenshotMockLLMService and a UI-test StandInModel, and the local-server services sit inside #if false, grep run 2026-10-20]`

### A shortcut for exact values

> **In plain words**
>
> If the question asks for one exact value, like a phone number or a torque figure, the app first tries to copy it straight out of your documents. The model is asked whether that value answers the question. If it does, you get it at once, with no reading sessions, no written answer and none of the nine checks, so it's marked Not Checked.

This applies to a lookup or a precise-value question that isn't conceptual. Deep Think and Maximum first run the specification-table search over every passage the question can draw on, and the value extractor on what it finds. If nothing locks, they run one full search (35 passages in Deep Think and 50 in Maximum, at a 0.03 similarity floor) and try the extractor again. A value locks at 0.82. Since 5.8 one short model call judges whether it answers the question, and one that doesn't is set aside. A value that passes is returned with no session, no source-only check and none of the nine checks. Otherwise the orchestrator starts. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+AgenticQuery.swift:124-330 (executeAgenticPrecisionLookupIfAvailable), EvidenceScoringPolicyService.swift:83 at v5.9.0, read 2026-12-24; RAGService+AnswerFinishing.swift:452, VerificationOutcome.swift:33-60, MessageBubbleV2.swift:722, read 2026-10-20]`

### Before any session: searching several ways

> **In plain words**
>
> The app writes up to five ways of putting your question, searches your library for each one, and merges the results into one stack of the twenty best cards. It checks that the stack is about your question, and stops with "I couldn't find information about" it if it plainly isn't. Then it grades the stack, and the grade decides what happens next. A strong stack gets the reading sessions. A middling or weak one gets a single written answer from what was found.

First the question is planned. The planner asks Apple's on-device model for a guided plan, and falls back to rules only when the model is unavailable or fails. Since 5.8 a plan is kept for 120 seconds for the same question, mode and tool setting, so the decision to search, the search phrasings and the mode choice share one model call. If the plan says the question needs no documents, the model answers it on the device without them. A word-based self-critique, with no model call, then looks at that answer, and one search and one synthesis follow if it finds the answer ungrounded. `[evidence_level: code_verified, confidence: exact, evidence_source: QueryExecutionPlannerService.swift:68-101, 104-136; AgenticOrchestrator+SelfRAG.swift:30-240 at v5.9.0, read 2026-12-24; AgenticOrchestrator.swift:137-146, read 2026-10-20]`

Otherwise, in order:

1. **Search phrasings.** There are up to 5. They're the planner's own when it has 3 or more or reads the question as a direct lookup. Otherwise they come from one on-device call of 200 tokens, with fixed phrasings as the fallback.
2. **A full search for each phrasing**, at 15 passages and a 0.05 floor. The first runs alone, and since 5.8 the rest run two at a time. Each search sends an overview question to the summaries, embeds the phrasing, runs the keyword and vector search, the cross-encoder, MMR with the library's λ and the similarity floor, adds neighboring passages within the on-device budget, and places the results best at both ends (step 5). It has no HyDE, no contextual compression and, since 5.8, no specification-table search.
3. **Fusion.** The lists are merged by reciprocal rank (k = 60). Since 5.8 each search is ranked by score first, so its placed order isn't read as a ranking. Each passage is scored 0.6 by its best reranker score and 0.4 by its fusion score, and the top 20 are kept. If the phrasings found nothing, the original wording is searched again.
4. **Relevance gate.** A top score above 0.6, or half of the question's keywords found in the passages, passes with no model call. Under 10% of the keywords fails. In between, one on-device YES or NO call over the first 3 passages decides. When the keyword overlap is under 10% and the check fails, the run ends with an answer saying the information wasn't found in your documents. A failed check on an excellent or good stack downgrades it to moderate.
5. **More passages.** A moderate or low stack gets graph expansion: one on-device call names up to three search terms found in the passages, and each gets a search of 4 passages. Every stack gets its cross-references followed. The stack is then graded again.
6. **Quality band**, from the stack's scores. Since 5.8 the bars are the same on every device and in both modes. Excellent means a top score above 0.60 and a top-three average above 0.50. Good means above 0.45 and 0.37. Moderate means a top score above 0.25 or a top-five average above 0.22. Anything else is low.

`[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator+Retrieval.swift (generateSearchQueries, rankedForFusion, the relevance gate), RAGService+ToolHandler.swift:369-376, 472-480, AgenticPolicyService.swift:108-137 (retrievalQuality), DeviceCapabilityService.swift:1219-1237 (optimizedAgenticConfig, escalation threshold 0.50) at v5.9.0, read 2026-12-24]` `[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator.swift:180-377, AgenticOrchestrator+Retrieval.swift:785-930, 1055-1244, 1403-1479, RAGService+ToolHandler.swift:143-521, HybridSearchService.swift:1230-1265, read 2026-10-20]`

| Band | Deep Think | Maximum |
|---|---|---|
| excellent | The reasoning chain, then research rounds if coverage fell short, then the Self-RAG check | Maximum's own loop, then one Self-RAG 2.0 check |
| good | One reworded search, then the reasoning chain, then the Self-RAG check. No research rounds | One reworded search, then the reasoning chain with Maximum's settings. No Self-RAG check |
| moderate | One reworded search, then **one** synthesis call. No chain | The same |
| low | Speculative RAG (three candidate answers), and if that falls short of its bar, a decomposed pipeline for a many-sided question or one broader search, then one synthesis. No chain | The same |

So **the reading sessions run only on an excellent or good stack**. From 5.7 Deep Think's Self-RAG check runs on every device, where through 5.6 an A17 Pro skipped it. `[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator.swift:386-985, read 2026-10-20; runsDeepThinkSelfRAG at AgenticOrchestrator.swift:47-49 at v5.9.0, 2026-12-24]`

### Choosing tools

> **In plain words**
>
> In Deep Think and Maximum the model is never handed a tool. It can't decide to search, open a document or count something. The app's own code does the searching. What the model decides is smaller: how to word the searches at the start, which sections to read first, and, in a research round, whether to answer now or which words to search for next. It writes that choice as text, and the code acts on it.

Six tools are registered with Apple's framework: retrieve evidence, inspect a document, compare a topic across documents, a library overview, count a pattern, and search an exact pattern. Two of Apple's own, OCRTool and SpotlightSearchTool, are added on iOS and macOS 27 only when two hidden settings are on, and nothing in the app turns them on. A session gets tools only when its call leaves them on, and no Deep Think or Maximum call does. Standard takes them away as soon as its context is assembled. In a research round the model replies `[ANSWER]` or `[SEARCH: words]`, and the code runs that search. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelToolRegistry.swift:259-386 (the hidden settings are systemTools.ocr.enabled and systemTools.spotlightSearch.enabled), FoundationModelSessionFactory.swift:24-32, AgenticOrchestrator+ReasoningChain.swift:623 (disableToolsForSession = true), RAGService+Agentic.swift:87-132, RAGService+QueryContext.swift:1120-1141, AgenticOrchestrator+Research.swift:263-315, read 2026-10-20]` `[evidence_level: grep_verified, confidence: exact, evidence_source: all 14 generateWithProperConsent calls in AgenticOrchestrator.swift pass disableTools: true or the session flag, all 10 generateWithFreshSession calls are in that file, the source-only sessions are created without tools, and nothing writes the two system-tool settings, grep run 2026-10-20]`

### Carrying a notepad between sessions

> **In plain words**
>
> The desk is cleared between sessions. So the librarian carries a notepad from one session to the next: a short copy of the notes so far, and the parts of the question that still look unanswered. The stack was cut into separate handfuls before the first session, about four cards each with a small window and up to seven with a larger one, and each session reads the next handful. Nobody goes back to the shelves in between.

A single session is limited to the device's window (4,096 or 8,192 tokens), so a hard question is answered across a chain of sessions. Deep Think's chain runs up to 8 on every device, research rounds can follow it, and Maximum's own loop runs up to 50. A session only reads. The reasoning chain works like this:

- **Title routing, once.** One on-device call (256 tokens) sees a menu of section titles of up to 1,800 characters and names up to 8 to read first. The stack is reordered by that choice and nothing is dropped. It's skipped for fewer than 4 passages.
- **Every window is built before session 1**, as separate slices of the same stack: 4 passages in a 4,096-token window, and up to 7 in a window of 8,000 or more. When the system can count tokens (iOS and macOS 26.4 or later), a window holds whole passages within at most 3,200 tokens, less on a small window after the 700-token reply, the carried text and 656 tokens of fixed reserve. Otherwise the sentences that match the question are taken from the window's passages, up to 3,500 characters, and the last window overlaps the one before when the stack isn't a multiple of 4. Since 5.9 each passage's label carries its page.
- **Building stops when the stack runs out**, so the number of sessions is the number of separate windows, at most 8. For the usual 20-passage stack that's about 5 with a 4,096-token window and about 3 with 8,192.
- **Each session**, in order: a one-second pause when iOS 27 asks apps to ease off, the stop check (from the fifth session), the next window, then **one on-device model call** of at most 700 tokens with tools off. On a context overflow the prompt is cut to 70% and then 40% and tried again. **No session searches, reranks or packs anything new.**

`[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator+ReasoningChain.swift (chainChunkCap, maxChunksPerSession, the window plan and labels), SessionEvidencePlan.swift at v5.9.0, read 2026-12-24]` `[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator+ReasoningChain.swift:60-178, 231-440, 306, 415-465, 470-738, SessionEvidencePlan.swift:29-75, read 2026-10-20]`

What each session's prompt carries (the first session has only the question and its documents):

| Part | What it holds |
|---|---|
| QUESTION | The question as asked |
| STILL UNANSWERED | Up to 3 open sub-questions from the fact bank |
| PRIOR FINDINGS | Each earlier session's notes, cut to 400 characters at a sentence end, 1,200 in all. Past three sessions the older notes become one line of up to 250 characters each (800 in all), and the last two stay |
| SESSION OBJECTIVE | Built from the open sub-questions ("prioritize coverage for…"), or a request to pressure-test the answer when none are open |
| DOCUMENTS | The session's own window: whole passages when sized in tokens, or up to 4,000 characters in the first session and 2,200 after |

`[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator+MultiChain.swift:172-374, read 2026-10-20]`

**The fact bank** holds at most 1,500 characters of claim sentences cut from each session's notes, with their [S#] markers. Nothing checks them against the passages. Its sub-questions come from fixed templates, with no model call: "evidence", "benefits" and "effects" each followed by the question's first three topic words, one line for each of "effect", "affect", "benefit", "harm", "cognitive", "how" or "why" that the question contains (the first two give the same line), and always "specific details values numbers" and "notes warnings exceptions". A sub-question counts as answered once any claim shares one word of four or more letters with it.

**In Deep Think the bank's claim text never goes into a prompt.** It drives the coverage, novelty and stop decisions and the STILL UNANSWERED line. Only Maximum's running answer and final synthesis read it. `[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator+Maximum.swift:88-438, 128-210, 496, 540, 1045, 1293, AgenticOrchestrator+MultiChain.swift:205-225, read 2026-10-20]` `[evidence_level: grep_verified, confidence: exact, evidence_source: asContext() is called only at AgenticOrchestrator+Maximum.swift:1310 and 1370, grep run 2026-10-20]`

### Writing the answer from the notes

> **In plain words**
>
> When the reading is done, the librarian writes the answer. In Deep Think the cards the notes cite are put back on the desk beside the notes, so the answer is written from both.

**Deep Think.** With two or more usable notes, one call writes the answer. Since 5.8 it reads the notes and the passages they cite, most cited first, and then others that were read. The notes take at most 35% of the space. The whole budget is 1,890 tokens with a 4,096-token window and 5,986 with 8,192, and the answer can be up to 1,500 tokens. It opens with one sentence that answers the question.

It writes from the notes alone, up to 3,000 characters of them, when the reading sessions may go to Private Cloud Compute because you picked it, when the system can't count tokens, when no passage fits, or when the model refuses the longer prompt. An answer that's cut off is written once more, and if that fails the combined notes stand in for it. With one usable note, that note is the answer. This is the one call of the chain that isn't pinned to the device, so on Hybrid it can go to Private Cloud Compute after consent. `[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator+ReasoningChain.swift:1221-1510, SessionEvidencePlan.swift:183-290 at v5.9.0, read 2026-12-24]`

**Maximum's last step depends on the stack's grade:**

| Stack | What Maximum's last step reads |
|---|---|
| excellent | The top source passages themselves, up to 3,200 tokens, beside its fact bank. If the system can't count tokens (before iOS or macOS 26.4) or no passage fits, the fact bank and its latest notes alone |
| good | Its notes alone: the latest first, up to 5,000 characters. With fewer than 3 notes, the last note is the answer |
| moderate or low | There are no notes. One synthesis reads the passages in rank order |

On a good stack Maximum runs Deep Think's chain with its own settings: up to 50 sessions but still one per window, no early stop before the ninth, and an "exhaustive" synthesis of up to 1,500 tokens at the end. `[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator+Maximum.swift (synthesizeFinalUnlimitedAnswer at 1351, maximumSourcePassagesPrompt at 1556), AgenticOrchestrator+ReasoningChain.swift:1128-1220 (the exhaustive synthesis from notes), AgenticOrchestrator+Retrieval.swift:339 (executeDirectSynthesis), SessionEvidencePlan.swift:142-180, AgenticPolicyService.swift (the chain's policy) at v5.9.0, read 2026-12-24]`

### Maximum's own loop

> **In plain words**
>
> On a strong stack, Maximum first goes back to the shelves once for a much bigger pile. Then it reads three new cards per session, carrying its notes forward, and writes a fresh draft answer every five sessions. Its limit is fifty sessions, and lower for a small pile. In practice it stops once it has read every card, after at least five sessions. Then it writes the final answer from the best cards and its bank of facts.

- **One big search, before session 1:** 50 passages, plus three fixed rewordings of the question at 20 each, merged with the stack.
- **The ceiling** is min(50, max(8, ceil(pile ÷ 3) × 1.5)) sessions, so a pile of 60 passages allows 30.
- **Each session** takes the next 3 passages it hasn't read (starting over once all are read), takes the sentences that match the question into 2,500 characters, and makes one on-device call of up to 1,000 tokens with tools off.
- **Every 5 sessions** an on-device call writes a running answer from the fact bank's claims, the two latest notes and the first 400 characters of the running answer before it. What a session's prompt carries depends on its number: sessions 2 to 5 get the last two notes at 150 characters each, and sessions 6 to 15 the first 300 characters of the running answer. The first session, and those after the fifteenth, get only the question and their passages.
- **After the loop**, one synthesis writes the answer, as in the table above. A refinement call follows only when that synthesis had no passages, there are more than 8 notes, and the answer runs past 800 characters. Neither call is pinned to the device. Self-RAG 2.0 then checks the answer once, with no retry, and blends its confidence with the loop's.
- **"200,000 tokens" isn't enforced in either loop.** Maximum's configuration carries `maxTotalTokens: 200_000`, and that field is read in only two places: the decomposed pipeline and research rounds.

`[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator.swift:396-473, AgenticOrchestrator+Maximum.swift:554-1189, 590-601, 828-948, 1095-1104, 1213-1285, 1295-1349, 1351-1518, AgenticOrchestrator+MultiChain.swift:17-100, AgenticPolicyService.swift:153-165, AgenticOrchestrator+Types.swift:140-149, read 2026-10-20; the synthesis and refinement again at v5.9.0, 2026-12-24]` `[evidence_level: grep_verified, confidence: exact, evidence_source: maxTotalTokens is read only at AgenticOrchestrator+Retrieval.swift:620 and AgenticOrchestrator+Research.swift:114, grep run 2026-10-20]`

### Knowing when to stop

> **In plain words**
>
> **Deep Think** reads every handful it has unless three things are true at once, from the fifth session on: it's as sure as it aims to be, enough parts of the question look answered, and the last sessions brought back nothing new. It also stops when the model itself writes that the answer is complete, or that it isn't in the documents. With the usual stack it reads every handful.
>
> **Maximum's own loop** has two separate reasons to stop, and either is enough. *Either* the question is answered well enough, *or* the last few sessions added nothing new, or every card in its pile has been read, once at least five sessions have run. An earlier version needed both at once. The score could never climb high enough for that, so the loop ran all fifty sessions every time.

**Deep Think's chain** ends at the first of these:

1. **The windows run out.** There's one session per window, and at most 8 on every device.
2. **All three at once, checked from the fifth session:** confidence of 0.95, **and** sub-question coverage of 0.55 (0.70 with four or more sub-questions), **and** nothing new. Nothing new means two sessions in a row with novelty below 0.18, two in a row saturated (more than 85% of the latest notes' longer words already in earlier notes, with low novelty and no sub-question newly answered), or windows covering 85% of the stack's documents.
3. **The model's own signal**, from the second session: a reply containing "ANSWER COMPLETE", "NOT FOUND IN DOCUMENTS" or "DOCUMENTS DO NOT CONTAIN" ends the reading and goes to the synthesis.

`[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator+ReasoningChain.swift:495-529, 836-852, AgenticPolicyService.swift:294-332, read 2026-10-20; the 0.95 target for every device at DeviceCapabilityService.swift:1227-1237 (optimizedAgenticConfig) at v5.9.0, 2026-12-24]`

The confidence it compares is mostly a function of how many sessions have run: log(n + 1) ÷ log(budget + 1) × 0.68, plus coverage × 0.18 and bonuses of at most 0.17, less a saturation penalty. Any `CONFIDENCE:` figure the model writes is blended in at 20%. With the usual 20-passage stack and a 4,096-token window there are five sessions. By the fifth session's check the formula gives at most about 0.85, or 0.88 with the model's own figure, so the chain reads every window. With an 8,192-token window there are about three, and the check never comes. `[evidence_level: inferred, confidence: high, evidence_source: worked from AgenticPolicyService.swift:366-409 with the 8-session budget the chain passes, not measured on a device]` A repetition stop also exists in the chain's code, in a branch that runs only when there's no evidence confidence. Deep Think and Maximum always have it, so it can't run. `[evidence_level: code_verified, confidence: exact, evidence_source: AgenticPolicyService.swift:366-409, AgenticOrchestrator+ReasoningChain.swift:887-944, 950-1034, read 2026-10-20]`

**Maximum's own loop** ends at the first of these:

- **Completed:** confidence of at least 0.98 **and** sub-question coverage on target (0.55, or 0.70 with four or more sub-questions).
- **Converged:** nothing new (two sessions in a row with novelty below 0.18, three in a row saturated, or every passage in the pile read), checked from the sixth session on, so at least five sessions have run.
- The session ceiling, three failed or empty sessions in a row, or cancellation between sessions.

`[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator+Maximum.swift:657-748, 960, 1030, 702-708, AgenticPolicyService.swift:315-323, 334-364, read 2026-10-20]`

Its confidence uses the same formula with a 50-session budget, so it grows slowly, and the code's own note says device runs peaked at 89%. So in practice a run ends when every passage has been read, when new sessions stop adding anything, or at the ceiling. `[evidence_level: inferred, confidence: medium, evidence_source: the note at AgenticOrchestrator+Maximum.swift:673-686, not measured here]`

> **A stop rule I tried and dropped**
>
> I also tried "stop when no new part of the question gets answered." It made things worse. The list of parts had been stuck since the first session because one part of the question wasn't in the documents. But the sessions were still finding better evidence for the parts already covered, and stopping early cut them off before they found the one quote that supported the answer. That signal is still logged, and it no longer ends a run.

These are three device runs of Maximum's own loop on the same library and question, on 2026-07-31 (the coverage-plateau entry in `Docs/Archive/CHANGELOG_2.0_to_5.2.md`):

| Stop rule | Sessions | Answer length | Verified citations |
|---|---|---|---|
| Ceiling only, no convergence | 50 | 48 | 0 |
| Saturation convergence | 23 | 209 | 1 of 2, accepted |
| Coverage plateau | 8 | 67 | 0 of 1, retried |

Coverage was flat from the first session because one sub-question was never in the library. Novelty stayed at 61 to 86%, because the loop was still adding to sub-questions already covered. The log line now appears after 6 flat sessions in Maximum's loop. `[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator+Maximum.swift:718-734, read 2026-10-20]`

### Going back out for more

> **In plain words**
>
> Going back to the shelves never happens in the middle of the reading. In Deep Think it happens after the answer is written from a strong stack. If parts of the question still look unanswered, or the answer reads like a miss, the app runs a few research rounds. In each one the model looks at what it has and either answers or names the words to search for, and the app runs that search. In Maximum it happens before the reading, in one big search.

- **Research rounds (Deep Think, excellent stack only)** start after the chain's synthesis when sub-question coverage ended below its target or the answer reads like a miss. The search is the question plus "Still unanswered:" and up to three open sub-questions. Research begins with one full search of 20 passages, then runs up to 5 rounds. Each round is one on-device call of 900 tokens that replies `[ANSWER]` or `[SEARCH: words]`, followed by a new search for those words. That call sees only the first 2,000 characters of what research has gathered (cut to its last 6,000 once it passes 8,000). It stops after 5 rounds, at the token budget, or after 180 seconds. Its answer replaces the synthesis only if it isn't a miss, isn't a dump of raw evidence, passes `shouldAcceptReplacement` and agrees with the synthesis. Then it's returned at once, without the Self-RAG check.
- **The Self-RAG check (Deep Think, excellent or good stack)** scores the answer's relevance to the question by its words, and the share of its citations that point at a real passage. It retries when relevance is below 0.35, when the answer says its sources don't cover the question while citing them, or when half or fewer of the citations check out. A retry is a research run of 3 rounds, and since 5.8 that happens at most once.
- **Maximum's big search** is its one trip, before its loop.
- **Maximum's mid-loop expansion can't happen.** The branch that would add up to three more searches needs three saturated sessions in a row. Saturation is scored only once there are three notes, so that streak first exists at the top of the sixth session. The "converged" check runs first in the same pass, is already true then, and ends the loop. `[evidence_level: code_verified, confidence: high, evidence_source: AgenticOrchestrator+Maximum.swift:664-825, AgenticPolicyService.swift:395-402, read 2026-10-20, not run]`

You can also end the extra work yourself. While research, the verification loop, Maximum's refinement or the source-only check is improving an answer that already exists, the app offers to finish with the answer it has. `[evidence_level: code_verified, confidence: exact, evidence_source: finishAnswerNow() in RAGService+ChatHistory.swift:224-245, called from ChatScreen+Actions.swift:449 and ChatScreen+Sending.swift:194; loopMayRunResearch in AgenticOrchestrator+SelfRAG.swift:402 at v5.9.0, read 2026-12-24]` `[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator.swift:527-542, 586-633, AgenticOrchestrator+Research.swift:58-315, AgenticOrchestrator+Retrieval.swift:720-769, AgenticOrchestrator+SelfRAG.swift:468-647, 649-716, AgenticPolicyService.swift:153-255, read 2026-10-20]`

### How much each device gets

> **In plain words**
>
> Since 5.8 Deep Think aims for the same confidence on every device, 95%, and gets at most eight reading sessions. A device with more than 16 GB of memory gets a larger budget for the extra work around them.

| Mode | Steps | Token budget | Confidence target | Escalation threshold |
|---|---|---|---|---|
| Deep Think, any supported device | 12 × (memory ÷ 16 GB, at least 1), at most 32 | 56,000 × the same, at most 128,000 | 0.95 | 0.50 |
| Maximum, any device | 50 | 200,000 | 0.98 | 0.50 |

`[evidence_level: code_verified, confidence: exact, evidence_source: DeviceCapabilityService.swift:1219-1237 (optimizedAgenticConfig), AgenticOrchestrator+Types.swift:140-149 at v5.9.0, read 2026-12-24]`

Neither budget caps the chain. The step budget caps the decomposed pipeline's sub-searches, at the budget less 2, and the token budget is checked only in that pipeline and in research rounds. What does change with the device is its window: 4,096 tokens means more, smaller sessions, and 8,192 fewer, larger ones. `[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator.swift:53-67, AgenticOrchestrator+Retrieval.swift:618-620, AgenticOrchestrator+Research.swift:114, RAGService+AgenticQuery.swift:438-444, read 2026-10-20]`

### Backing off when the device is under pressure

> **In plain words**
>
> If the device gets critically hot or critically low on memory, the app does less work. A low battery doesn't change anything.

There are four levels: Full Quality, Balanced, Power Saver and Emergency. By default only two states lower the level. A critical thermal state picks Emergency, which allows 10 candidates and turns off rewriting, neighboring passages, HyDE and compression. Critical memory pressure picks Power Saver, which halves the candidate cap and turns off HyDE and compression. Balanced is never picked automatically.

At Full Quality the candidate cap is 250 on every supported device since 5.8. A question of three words or fewer without a question mark is capped at 10. A complex one is capped at 50, which means one with several parts, more than 25 words, or a word such as "explain" or "compare". Between reading sessions, both loops pause one second whenever iOS 27 asks apps to ease off, and no session is dropped. `[evidence_level: code_verified, confidence: exact, evidence_source: AdaptivePipelineOptimizer.swift:58-75 (recommendedOptimizationLevel), 114-300, 350-425, 634-662 at v5.9.0, read 2026-12-24; AgenticOrchestrator+ReasoningChain.swift:482-487, AgenticOrchestrator+Maximum.swift:657-663, read 2026-10-20]`

> **What this is not**
>
> It isn't an agent that acts in the world. It can't write to, send or change anything, and it does nothing outside answering a question. It writes its own search phrasings, takes its sub-questions from fixed templates, picks which sections to read first, decides from scores when to stop reading, and in a Deep Think research round can name the words to search for next. It's never handed a tool. `[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator+Retrieval.swift:785-930, AgenticOrchestrator+ReasoningChain.swift:60-178, AgenticOrchestrator+Maximum.swift:128-181, AgenticOrchestrator+ReasoningChain.swift:495-529, AgenticOrchestrator+Research.swift:263-315, AgenticOrchestrator+ReasoningChain.swift:623, read 2026-10-20]`

## 08. How well it works

*It does well on everyday questions and on single values from tables. It does much worse on open questions about research papers. The tables for every mode and release are in the [README](../README.md), and this section gives the latest line and the first outside test.*

> **In plain words**
>
> I test the app by asking it questions I already know the answers to, and counting how many it gets right. Some of the test documents are mine. The harder set is real research papers with questions written by other people, and the app does considerably worse on it.

### What is measured now

These are 5.9's figures on build 515's code. They were run in the iOS 27 Simulator on my M3 Pro Mac, which uses the Mac's on-device model, so they aren't iPhone runs.

| Set | Standard | Deep Think | Maximum |
|---|---|---|---|
| 20 everyday questions over synthetic documents, each asked twice | 100% (40 of 40) | 100% (40 of 40) | 100% (40 of 40) |
| 158 single values from tables in 7 research papers | 90% (142 of 158) | 85% (135 of 158) | not run |
| QASPER, 22 yes or no questions, 88 answers | 63% (55 of 88) | not run | not run |
| QASPER, 59 other questions, 118 answers | 40% (47 of 118) | not run | not run |

QASPER is a public set of questions about research papers, asked here with 3 and with 10 papers in the library. Almost every row is one run per build, and one build moves by a question or two between runs, and by about six on the last row. On QASPER, Standard also made up an answer to 4 of 83 questions with 3 papers and 5 of 83 with 10. `[evidence_level: artifact_derived, confidence: high, evidence_source: README.md ("What 5.9 measured, mode by mode", "What it doesn't do well yet"), BenchmarkRuns/LEDGER.md:2239-2253, 2370-2371, 2441 (Standard on QASPER), read 2026-12-24]`

### The first outside test, August 2026

The first test on material I didn't write was QASPER with 40 research papers and 83 cases, in Standard. It ran before the search models were replaced in 5.8, so it describes an older app.

| Measure | Result |
|---|---|
| Cases scored | 77 of 83 |
| Right, by exact match | 34: 0.410 of the 83 attempted, 44% of the 77 scored |
| The right document in the top 10 | 0.54 to 0.82, depending on the stage |
| Reranking nDCG@5 | 0.64 |
| Final context, recall@10 | 0.81 |

That accuracy is a floor. It's an exact match against expected answer patterns, so a right answer in other words counts as wrong. nDCG and recall are 0 to 1 scores for how high, and how often, the right document appears in a list. `[evidence_level: artifact_derived, confidence: high, evidence_source: Docs/AuditArtifacts/Benchmarks/20260812-215108-matrix.md ("34/77 correct (44%) ... 83 attempted" and the per-stage table), BenchmarkRuns/PROGRESSION.md (the qasper-overnight row), Docs/EVALS.md QASPER row, read 2026-12-24]`

### Where the failures were

On 2026-08-21 I took 24 of those cases apart, and found two problems of about the same size:

- The passage with the answer **didn't reach the model** in 10 of 24.
- When it did, the answer was **still wrong** in 7 of 14.

Every plan before that had assumed one of the two was the main problem. `[evidence_level: artifact_derived, confidence: high, evidence_source: BenchmarkRuns/LEDGER.md:888-892, read 2026-12-24]`

> **What the August numbers don't show**
>
> - **One case either way at 24 cases is noise.** Two runs of the same build, which differed only in debug output printed after generation, scored 11 and 10 of 24. Nothing smaller than about a four-case swing means anything in the accuracy column. The per-stage figures are steadier.
> - **How the modes compare.** On the same papers Deep Think scored 2 of 8 against Standard's 4 of 7 in its first paired run (2026-08-19), and 9 of 25 against 10 of 25 in its largest (overnight from 2026-08-20). Each is a single run in the Mac benchmark harness at a forced temperature of 0.7, which doesn't reproduce the shipping app, and 25 cases can't settle a gap that small. `[evidence_level: artifact_derived, confidence: high, evidence_source: BenchmarkRuns/LEDGER.md rows paired-retry and overnight-25case-nodeadlock with its accuracy line "deep-think 9/25 (36%), standard 10/25 (40%)"; Docs/LIMITATIONS.md Product Limits and Technical Limits, read 2026-10-27]`
> - **Some runs can't be checked again.** Three run folders were deleted before I'd read them a second time. The ledger marks those rows unauditable.
> - **Recall by document is generous.** It credits a whole document when any chunk of it appears, which raised recall@1 on runs where a summary was added.

An earlier version of this page quoted other figures, from a test set written together with its own questions. I withdrew them on 2026-08-21, and the reasons are in the record linked at the end of this page.

`BenchmarkRuns/LEDGER.md` is the full record: what each run tested, the rule set before it started, and what it settled. `BenchmarkRuns/PROGRESSION.md` holds the August figures in one table.

## 09. What it can't do

> **In plain words**
>
> An answer is only as good as what the app could read out of your files. If a scan is blurry or a layout is unusual, the words it extracted may be wrong, and everything after that uses the wrong words. A citation shows you what supported an answer, and isn't proof that the answer is right. A confidence percentage is a signal and not a guarantee.

### Known limits and uses to avoid

They're listed, with the evidence for each, in [LIMITATIONS.md](LIMITATIONS.md). The ones you're most likely to run into are under "What it doesn't do well yet" in the [README](../README.md).

## 10. Word bank

*First every step of both pipelines, in running order. Then the terms used above, each with a plain meaning and a technical one.*

### Every step, in order

#### Reading a document: six steps

| Step | In plain terms | Technical name |
|---|---|---|
| `1` | Get the words out of the file | Parsing and extraction: PDFKit text layer, Vision document recognition, Office XML, RFC 4180 CSV, speech transcription |
| `2` | Cut it into overlapping index cards, and keep a table whole when it fits | Structure-aware chunking: a 260-word target under a 310-word ceiling, up to 50 words of overlap, tables whole up to 380 words (a longer one is split by rows), a summary chunk for each table, and a prefix naming the document and section |
| `3` | Highlight names, dates and section headings | Named entity recognition and metadata tagging. The entity tags aren't a searchable column |
| `4` | Check each card fits before filing it | Token gating: a chunk over 430 tokens is split into parts of at most 420, under the embedding model's limit of 510. Citations are by chunk, with page and quote |
| `5` | Give each card a position on a map of meaning | Dense embeddings, 384 dimensions, Core ML |
| `6` | File every card twice, and leave bookmarks | FTS5 word index with Porter stemming (the document and its pages before chunking, each chunk after its vector) plus one flat vector file in arrival order, with page-level checkpoints. After the save, one overview summary per document, its tags and suggested questions (for a file read in pieces, from 5.9.1) |

#### Answering a question

This table is Standard's path, the default. Deep Think and Maximum leave it before step 0 and run their own searches and reading loop (section 07). A cell that names a mode says where the step differs by mode. `[evidence_level: code_verified, confidence: exact, evidence_source: the lines cited at each step in section 03 and in section 07, read 2026-10-20 and 2026-12-24]`

| Step | In plain terms | Technical name |
|---|---|---|
| `0` | Load this library's word list | Corpus vocabulary cache, built or read back |
| `1` | Work out what "it" refers to | Query understanding. A lookup is kept literal, and another question is rewritten by the model only when it reads as ambiguous |
| `1.5` | Ask the question several ways | Query expansion. **Runs in no mode in Chat.** Deep Think and Maximum write up to 5 search phrasings of their own and run a full search for each |
| `1.5b` | Add words this library uses | Vocabulary expansion per library, not in the specification. **Runs in no mode in Chat**, because it's part of step 1.5. Deep Think's and Maximum's searches put synonyms from the library's vocabulary into a wider keyword query, tried only when the phrasing as written finds nothing |
| `1.5c` | Add names found in your documents | Gazetteer terms, collected at import, not in the specification. **Runs in no mode in Chat**, for the same reason. Deep Think's and Maximum's searches add up to 5 of them to that wider query |
| `1.6` | Decide what kind of question this is | Answer intent, by keyword rules with no model call: lookup, table lookup, procedure, compare, summarize, investigate, compute, findings. A question that matches no rule is investigate |
| `2` | Put the question on the map of meaning | Query embedding, 384 dimensions: one vector in Standard, one per search phrasing in Deep Think and Maximum. HyDE runs in no mode |
| `2.5` | Send whole-library questions to summaries | Summary routing: one summary passage per document (its first 150 words when the model fails), searched when the router reads the question as an overview with a confidence of 0.5 or more, or when the question asks for a definition |
| `3` | Search both filing systems and merge by position | Hybrid search: BM25 plus vector similarity over every vector, merged by weighted Reciprocal Rank Fusion at k=60 (a lookup weighs 0.45 meaning and 0.55 words), with a third list of table rows for specification and state questions |
| `3.5` | Promote cards from a fitting section | Section boost, not in the specification, reported as `boosted` in the measurements |
| `4` | Re-sort with a slower, better reader | Cross-encoder reranking over up to max(100, min(250, topK × 5)) candidates, more on the Performance and Full Power profiles, with rules as the fallback |
| `4.3` | Discard the weak candidates | Low-confidence filtering |
| `4.4` | Don't let one document fill the desk | Spread across documents |
| `4.5` | Drop near-duplicates | Maximal Marginal Relevance at the library's λ (0.6 by default, at least 0.85 for a procedure in Standard). Through 5.6 it removed nothing |
| `4.6` | Bring the neighboring cards too | Sibling expansion, 2, 3 or 5 per side by mode, with a check for repeated text in Standard |
| `4.6b` | Follow "see section 7.3" pointers | Cross-reference resolution, not in the specification. **Standard:** lookups only. **Deep Think and Maximum:** everything they found |
| `4.8` | Hunt directly for specification tables | Targeted table search that uses neither similarity nor the reranker, not in the specification. **Standard:** lookups. **Deep Think and Maximum:** only in the shortcut for exact values |
| `4.7` | Cross out irrelevant sentences | Contextual compression. **Runs in no mode** |
| `4.9` | Add a small map of sections and names | Graph-style context packing under a token budget, for investigate, compare and findings questions |
| `5` | Put the best material at both ends | Context packing: passages chosen in rank order, then placed best first and second best last when four or more fit. A lookup puts its best passage first, whole or cut at three fifths of the space, then matching sentences. A procedure keeps document order. About 3,190 tokens are left for passages in a 4,096 window |
| `5.9` | Assemble summaries directly | Extractive summaries. **Can't run**, because the condition also needs the question to be extractive-first, and a summarize question never is |
| `5.10` | Copy exact numbers instead of generating | Extractive answering, **switched off at this step**. The same extractor still answers value questions elsewhere (step 5.10 in section 03) |
| `6` | Write the answer from the desk | Generation in one session of the device's window, with tools removed once the evidence is assembled. The route is planned after retrieval, and the answer streams as it's written. Since 5.8 the model then judges whether it answers the question |
| `6.5` | Repair the formatting | Markdown and citation repair, and for a lookup or a precise value the extracted value, which can replace the answer |
| `7` | Score how the search went | Quality assessment of the retrieval (top score, passage and source counts), not of the answer. That score is the answer's confidence, unless the source-only check lowers it |
| `7.5` | Run the nine checks | Verification gates A to I, once, after generation. In Standard the completeness check always passes. **Standard** can refuse under the rule in section 04. **Deep Think and Maximum** label only. The shortcut for exact values gets none |
| `8` | Bundle answer, citations and evidence | Result packaging |
| `8.1` | Turn the raw score into a chance of being right | Platt scaling, logged and shown as a thinking step, not as the answer's confidence |
| `9` | Record timings and system state | Response metadata |
| `10` | Draw it with sources you can tap | Markdown rendering with citations resolved to passages |

### Reading documents

**Chunk.** One index card, about 260 words.

- *Technical:* the unit a search returns. It has about 260 words and never more than 310, with up to 50 words of overlap and a document and section prefix, and it's split if it runs over 430 tokens. `[evidence_level: code_verified, confidence: exact, evidence_source: SemanticChunker+Chunking.swift:77-89, DocumentProcessor+Import.swift:404-427, DocumentProcessor+TokenLimits.swift:29-36, read 2026-10-20]`

**Atomic chunk.** A table kept whole.

- *Technical:* a table or list of up to 380 words kept unsplit, so a cell never loses its column header. A longer table is split by rows with its header row repeated, and every table also gets a summary chunk. `[evidence_level: code_verified, confidence: exact, evidence_source: DocumentProcessor+StructureChunks.swift:162-234, 515-543, read 2026-10-20]`

**Contextual prefix.** The document and section name written at the top of every card.

- *Technical:* a label added before embedding, so a chunk read on its own keeps what it's about.

**Token.** A piece of a word. Models count in tokens, and a text has more tokens than words.

- *Technical:* a sub-word unit. It's why a 310-word ceiling sits under a 510-token limit, and why a chunk over 430 tokens is split. `[evidence_level: code_verified, confidence: exact, evidence_source: DocumentProcessor+TokenLimits.swift:29-36, read 2026-10-20]`

**Embedding.** A pin on a map of meaning with 384 directions. Similar things land near each other.

- *Technical:* a 384-dimensional vector where cosine distance stands in for difference in meaning. The vectors sit in one flat file in the order they arrive, and a search compares the question with every one. `[evidence_level: code_verified, confidence: exact, evidence_source: BNNSVectorDatabase.swift:1040-1052, 1108-1205, read 2026-10-20]`

**OCR.** Reading words out of a picture of a page.

- *Technical:* optical character recognition, here through Vision's document request, which also returns table rows and columns.

**Full-text index.** The filing system that works by words.

- *Technical:* SQLite FTS5 with BM25 ranking and a Porter stemmer, so "documents" and "document" share a stem.

**Library isolation.** Each library is a separate room, and a question is only answered from the rooms you chose.

- *Technical:* every stored row and vector carries its library's identifier, and a search is limited to it.

**Checkpoint.** A bookmark, so an interrupted import goes on from where it stopped.

- *Technical:* page-level state plus a stable document ID, so resuming doesn't index the file as a new document.

### Finding evidence

**Retrieval.** Fetching the cards most likely to answer the question.

- *Technical:* choosing candidate chunks from the index for a query.

**Hybrid search.** Searching both filing systems at once, because they fail on different questions.

- *Technical:* vector and keyword retrieval run side by side, then merged.

**Rank fusion.** Merging two result lists by *position* and not by score, so the two systems never have to agree on a scale.

- *Technical:* Reciprocal Rank Fusion at k=60. It reads rankings only, so it needs no tuning between scales.

**Reranking.** A slower reader looks at the question and each card side by side.

- *Technical:* a cross-encoder that scores each question and chunk as a pair. It's more accurate than the embedder and too slow for a whole library.

**Diversity selection.** Don't pick five copies of the same paragraph. Each new card has to add something.

- *Technical:* Maximal Marginal Relevance: relevance minus similarity to what's already chosen.

**Small-to-big.** Search with small cards, then read with their neighbors.

- *Technical:* embed small chunks so the search is precise, then add the neighboring chunks for context.

**Lost in the middle.** Models skim the middle of what they're given, so the good material goes at both ends.

- *Technical:* language models attend more to the start and end of a context. In Standard, passages are chosen first and then placed best first and second best last, when four or more were chosen. A procedure keeps document order, and a lookup is placed this way only when its context is packed again for the device. Deep Think's searches use the same placement since 5.8. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGEngine.swift:496-501, 683-691, read 2026-10-27; RAGService+ToolHandler.swift:472-480 at v5.9.0, read 2026-12-24]`

**Summary routing.** Whole-library questions go to summaries, because no ten cards can describe a hundred documents.

- *Technical:* one summary passage per document, written by Apple's model after the import, or taken from the document's first 150 words when the model fails. There's no tree of summaries above it. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+ImportEnrichment.swift:29-98, DocumentSummaryService.swift:232-319, DocumentChunk.swift:89-104, read 2026-10-20]`

### Answering and checking

**Context window.** The desk. It holds a few pages, and everything competes for it, including the instructions.

- *Technical:* 4,096 or 8,192 tokens on the devices I've measured (section 00). The app reads the device's figure. The prompt, tool definitions, evidence, output format and answer all share it, and about 3,190 tokens of a 4,096 window are left for passages. `[evidence_level: artifact_derived, confidence: high, evidence_source: RAGService+SentenceExtraction.swift:90-92 (a device-log figure from an iPhone 16 Pro Max quoted in the code), read 2026-10-20]`

**Grounding.** What the answer says traces back to a page on the desk.

- *Technical:* each claim maps to retrieved evidence. Gate B measures it claim by claim, and Gate E by how close the answer is in meaning to the passages.

**Hallucination.** Stating something confidently that isn't in your documents.

- *Technical:* generation without support in the evidence. The QASPER runs count it as an answer made up for a question.

**Abstention.** Saying "that isn't in your documents" and not guessing.

- *Technical:* refusing to answer when the evidence isn't enough. It's an intended outcome.

**Verification check.** One of nine checks run on the finished answer.

- *Technical:* a fixed rule that always runs on the device, once, after the answer has streamed, and labels it. Only Standard can refuse on the checks, under the rule in section 04. Through 5.9 they also kept unsupported claims out of Standard's Fact Check list, and from 5.9.1 the list shows them as not found. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryPipeline.swift:934-960, StructuredAnswer.swift:979-1047, read 2026-10-20]`

**Calibration.** Turning the app's raw score into a percentage that means something.

- *Technical:* Platt scaling, which maps a raw score toward a probability.

**Citation.** A link you can tap, back to the card that supported a claim, with its page and a short quote.

- *Technical:* the chunk's ID with its page, a quote of up to 240 characters, the document name and the section path. It has no byte or character offsets.

**Private Cloud Compute.** Apple's cloud for its own models, used only with your permission. It can write the answer, and if you pick it in the model picker it can do Deep Think's and Maximum's reading too.

- *Technical:* Apple's stateless inference service. The app reaches it only after it has built a cut-down payload and has your consent. With Private Cloud Compute picked in the model picker, Deep Think's and Maximum's reading sessions can use it too (section 05).

**Execution receipt.** A record of where an answer ran, not where it was asked to run.

- *Technical:* intended, attempted, actual, fallback and completed targets, stored separately. The badge is computed from it.

**Agentic loop.** Reading in several sessions, going back for more when it's needed, and deciding when to stop.

- *Technical:* Deep Think reads slices of one search in fresh sessions, and goes back out only afterwards, in research rounds and the Self-RAG check's retry. It stops early on three conditions together, or on the model's own word that it's done. Maximum's own loop stops on either of two. No session has a tool (section 07). `[evidence_level: code_verified, confidence: exact, evidence_source: AgenticOrchestrator+ReasoningChain.swift:231-465, 495-529, 836-852, AgenticOrchestrator.swift:527-633, AgenticOrchestrator+SelfRAG.swift:468-552, AgenticOrchestrator+Maximum.swift:702-748, read 2026-10-20]`

## 11. Common questions

### Why not just give the whole document to an AI?

> **In plain words**
>
> Because the AI on your device can only look at a few pages at once, and a document can have four hundred. Sending your files somewhere with more room would mean uploading them, and the app is built so you don't have to.

The on-device model's window is a few thousand tokens (4,096 or 8,192 on the devices I've measured), so a document doesn't fit. And the library stays on the device by design, so handing it to a larger model isn't an option either. Retrieval-augmented generation works inside both limits.

### How do I know it isn't making things up?

> **In plain words**
>
> You can check it. Every citation opens the passage it came from, with the page and a short quote. Nine checks also run on the finished answer and label it, and in Standard they can take it back. They don't catch everything, so read the passage when the answer matters.

The nine gates run once, on the device, after the answer has streamed. Only Standard can refuse on them (section 04), Deep Think and Maximum answers are labeled, and a value from the shortcut for exact values gets none and reads Not Checked. A citation resolves to a passage with its page and a quote of up to 240 characters, not to a sentence. In the last measurement on research papers, Standard still made up an answer to 4 or 5 of 83 questions (section 08). `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryPipeline.swift:934-960, RAGService+AgenticQuery.swift:801-825, RAGService+AgenticQuery.swift:124-300, StructuredAnswer.swift:65-117, read 2026-10-20]`

### Does anything leave my device?

> **In plain words**
>
> Only if you allow it, and only for writing an answer, unless you pick Private Cloud Compute in the model picker, when Deep Think's and Maximum's reading sessions can go too. Reading your files, indexing, searching and the nine checks always happen on your device. When the app asks, it shows how much it would send and why. If you pick On-Device, the chat never uses Private Cloud Compute.

A new install is on Hybrid with Private Cloud Compute set to Ask when needed, so it asks once per question until you choose Always Allow or Deny, and it remembers either one. After Always Allow, or with Allow without asking set, it sends without asking. On Hybrid, Deep Think's and Maximum's reading sessions stay on the device, and only the steps that write an answer can go. With Private Cloud Compute picked in the model picker, the reading sessions can go too, behind the same permission (section 05). A library you keep in iCloud Drive, on a paid plan, is stored in your own iCloud as well. The full rules are in [Privacy and Routing](PRIVACY_AND_ROUTING.md). `[evidence_level: code_verified, confidence: exact, evidence_source: SettingsStore.swift:50, 453-461, RAGService+StandardRetrieval.swift:873-927, RAGService+Agentic.swift:137-220, read 2026-10-20; ModelExecutionPlanner.swift (requiresOnDevice) at v5.9.0, read 2026-12-24]`

### Why does it sometimes refuse to answer?

> **In plain words**
>
> Usually because the answer wasn't in what the search found, and I'd rather it say so than guess. Sometimes the checks also mark down an answer that was right.

A refusal can come at three points:

- **Before any writing.** In Standard, when what the search found isn't about the question, or when Library Settings asks for more strong passages than it found. Finding too little refuses only with reliability mode off. In Deep Think and Maximum, when the relevance gate finds the stack isn't about the question (section 07), or when the plan judges the evidence insufficient. In Standard that last case refuses only with reliability mode off. With it on, the default, the reliability fallback answers from the same passages (section 04).
- **After the nine checks, in Standard only.** When a check fails, and either reliability mode is off or the average of the checks' scores is below the bar (0.50, or 0.25 for a lookup). Otherwise an answer that failed a check is usually shown marked Unverified. With reliability mode off, an answer whose claims were all unsupported is a refusal too.
- **After the source-only check, on a lookup that asks for a precise value or a state.** This one doesn't hide the answer. It shows the draft under "[Needs Verification] This answer was drafted but could not be strictly verified against the retrieved evidence", with the reason. The exception is a lab-science question whose passages mix kinds of study, which gets "DOMAIN ISOLATION BREACH: Cannot answer reliably." and the reason, with no draft.

In Deep Think and Maximum a plan's refusal goes back to the step that asked for the answer, so it's the reply only when that step is the last one. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+QueryExits.swift:604-650, RAGService+QueryAnswer.swift:356-402, RAGService+AgenticQuery.swift:775-799, RAGService+AnswerFinishing.swift:422-554 (sourceOnlyOutcomeIfNeeded), ModelExecutionPlanner.swift:37-40, AgenticOrchestrator.swift:231-294, StructuredAnswer.swift:979-1012, read 2026-10-20]` `[evidence_level: code_verified, confidence: high (read in code, not seen on a device; that the refusal is the reply only when the last step abstains is inferred), evidence_source: SourceOnlyAnswerService.swift:450 (the draft under the warning) and 1174 (the domain abstention) at v5.9.0, read 2026-12-24; the planner's refusal returning to its caller, read 2026-10-28]`

### Does it work offline?

> **In plain words**
>
> Yes. Importing, searching and answering all work in airplane mode. There's no account and no API key to set up.

The path on the device needs no network. Only Private Cloud Compute does. When that isn't available the answer is written on the device, and the receipt records it.

### Why 29 steps? What are they?

> **In plain words**
>
> Six for reading and filing a document, and twenty-three for turning a question into a checked answer. They're all in the word bank above, each with a plain name. The code also has a few stages the published list doesn't, and those are there too.

There are six import steps and 23 query steps, where the 23 covers steps 1 to 9 of the specification. Step 0 warms a vocabulary cache before there's a question, and step 10 draws the finished answer, so neither is counted.

The code has five stages the specification doesn't: 1.5b, 1.5c, 3.5, 4.6b and 4.8. Two of them, 1.5b and 1.5c, sit inside step 1.5, which runs in no mode in Chat. Contextual compression (4.7) runs in no mode either, extractive summaries (5.9) can't run, and extractive answering (5.10) is switched off. Not every question runs every stage. These steps are Standard's, and Deep Think and Maximum run their own path (section 07).

## Corrections

Earlier copies of this page said things that turned out to be wrong, and corrected them in dated notes between the paragraphs. On 2026-12-24 I folded each correction into the text above. The withdrawn wording and its note are kept, word for word and newest first, in [the corrections record](Archive/HOW_IT_WORKS_corrections_through_2026-12-24.md).

Found after that:

- **2026-12-25, step 1.5c and its row in the step table.** The names come from your own documents, collected at import. The page said the app had lists prepared in advance. Was: "The app also has prepared lists of terms for common subjects. Standard doesn't use them, because this is part of step 1.5 too. Deep Think and Maximum use up to five of them, and only when a search with the question's own words finds nothing." and "The lists are gazetteers, added on top of the two expansions above." The step above it said "up to five terms from the prepared lists of step 1.5c", and the table said "Add known terms for the subject area".
- **2026-12-24, when it refuses, and five rows of the step table.** The page said Standard refuses "when the search finds too little", and that after the nine checks an answer is refused "when reliability mode is off, or when the average of the checks' scores is below the bar". Too little refuses only with reliability mode off, and the second rule applies only after a check has failed. The table said that neighbors are checked for repeated text in every mode, that a lookup's best passage goes in whole, that summaries are searched for overviews only, and that near-duplicate removal "has worked since 5.7". Checked in 5.9's `RAGService+QueryExits.swift`, `+QueryPipeline.swift`, `+QueryPreparation.swift`, `+ToolHandler.swift` and `+SentenceExtraction.swift`.
