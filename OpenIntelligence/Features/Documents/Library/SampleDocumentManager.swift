import CryptoKit
import Foundation

/// Describes a built-in sample file packaged for onboarding.
struct SampleDocumentDescriptor {
    let filename: String
    let `extension`: String
    let body: String

    /// Filename as it lands on disk and in the library, spaces hyphenated.
    var storageFilename: String {
        filename.replacingOccurrences(of: " ", with: "-") + "." + `extension`
    }

    /// Fingerprint of the body text, used to notice when a shipped sample has been
    /// rewritten between app versions.
    var contentHash: String {
        let digest = SHA256.hash(data: Data(body.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// True when `filename` is this sample as it actually sits in a library, including a
    /// copy that managed storage renamed to `…-2.md`, `…-3.md` and so on.
    ///
    /// Managed storage uniquifies a colliding name by appending `-<n>` (`WorkspaceSyncService`,
    /// counter from 2). Every call site here used to match `storageFilename` exactly, which
    /// made those copies invisible: a refresh never deleted them, the import guard never
    /// counted them, so each pass left one more behind. A capture on 2026-08-27 showed a
    /// General library holding five documents for three samples, having previously reached
    /// `-3`. Matching the numbered form as well is what stops them accumulating.
    ///
    /// Deliberately strict: only `<stem>-<digits>.<same extension>` matches. A user's own
    /// `OpenIntelligence-Product-Guide-notes.md` is not a copy and is never touched.
    func matchesStoredCopy(_ filename: String) -> Bool {
        if filename == storageFilename { return true }
        guard (filename as NSString).pathExtension == `extension` else { return false }
        let stem = (storageFilename as NSString).deletingPathExtension
        let candidate = (filename as NSString).deletingPathExtension
        guard candidate.hasPrefix(stem + "-") else { return false }
        let suffix = candidate.dropFirst(stem.count + 1)
        return !suffix.isEmpty && suffix.allSatisfy(\.isNumber)
    }
}

/// The Private Cloud Compute wording the samples use, chosen by the same compiler condition
/// that decides whether the PCC code is in the binary. A guide the engine retrieves and cites
/// as fact must describe the build it ships in, and until 2026-09-02 these strings were fixed.
enum SamplePCCCopy {
    static let compiledIn: Bool = {
        #if compiler(>=6.4)
        return true
        #else
        return false
        #endif
    }()

    /// Product Guide, "What makes OpenIntelligence different", point 3.
    static let productGuideBullet: String = compiledIn
        ? "**It runs on your device, and asks before anything leaves it.** Reading, indexing, searching and answering happen on Apple silicon, and the app works with no connection. On iOS, iPadOS and macOS 27, an answer too large for the on-device model, or a Deep Think or Maximum answer from more than one document, can be written on Apple's Private Cloud Compute (every answer, if you pick it in the model picker), but only with your permission. Pictures from Illustrate are made there too, under the same permission. By default a sheet shows you how much would be sent and why, and you approve it. The guide \"Apple Intelligence and Private Cloud Compute\" in this library explains it."
        : "**It runs on your device.** Reading, indexing, searching and answering all happen on Apple silicon. In this version every answer is written on the device, and the app works with no connection. Support for Apple's Private Cloud Compute is built into the app and arrives with iOS and macOS 27. The guide \"Apple Intelligence and Private Cloud Compute\" in this library explains what that will add."

    /// Product Guide, "Reading an answer", metrics bar bullet fragment.
    static let routeFragment: String = compiledIn
        ? "the route the query took (on-device, or Private Cloud Compute after you approved it)"
        : "the route the query took (on-device in this version)"

    /// Architecture guide, "Where the work runs", second bullet and the paragraph after it.
    static let architectureStatus: String = compiledIn
        ? "- **Private Cloud Compute** is Apple's server-side inference on Apple silicon servers, with no data retention and no access for the developer. This build includes it, on iOS, iPadOS and macOS 27. It writes the answer when the packed evidence won't fit the on-device window, for a Deep Think or Maximum answer drawn from more than one document, or for every answer when it is picked in the model picker. With it picked, Deep Think's and Maximum's working steps can go there too. Measured on an iPhone with the A18 Pro: roughly 86 tokens per second from Private Cloud Compute with 2.2 to 2.5 seconds to first token.\n\nNothing is sent without your permission. By default a consent sheet shows the request that would leave the device and its estimated size, and offers Always Allow or Just Once. After Always Allow, later answers are sent without asking. Pin routing to On-Device in Settings and the sheet never appears. The metrics bar under every answer names the route it actually took."
        : "- **Private Cloud Compute** is Apple's server-side inference on Apple silicon servers, with no data retention and no access for the developer. Support for it is built into this app and is compiled out of App Store builds by the toolchain those builds use, so nothing escalates today and every answer is produced on this device. It arrives with iOS and macOS 27. On a local build with that toolchain, the same iPhone measured roughly 86 tokens per second from Private Cloud Compute with 2.2 to 2.5 seconds to first token. That was measured on a build that isn't the one you're running.\n\nWhen Private Cloud Compute is enabled, nothing is sent without asking. A consent sheet shows the request that would leave the device and its estimated size, and offers Always Allow or Just Once. The metrics bar under every answer names the route it actually took."

    /// PCC guide, "What stays on the device?" heading line.
    static let staysOnDeviceIntro: String = compiledIn
        ? "Everything except the model's writing and, on iOS, iPadOS and macOS 27, pictures from Illustrate. Those leave only when you allow Private Cloud Compute:"
        : "In this version, everything:"

    /// PCC guide, the generation line in that list.
    static let staysOnDeviceGeneration: String = compiledIn
        ? "- answer generation with the on-device Foundation Model, unless you allow Private Cloud Compute"
        : "- answer generation with the on-device Foundation Model"

    /// PCC guide, the section that used to be "When does Private Cloud Compute arrive?".
    static let availabilitySection: String = compiledIn
        ? "## When is Private Cloud Compute used?\n\n**Only when you allow it.** On iOS, iPadOS and macOS 27 this build can route a request there when the packed evidence won't fit the on-device model, for a Deep Think or Maximum answer drawn from more than one document, and for every answer when you pick it in the model picker. With it picked, Deep Think's and Maximum's working steps can go there too:\n\n- **Nothing is sent without your permission.** By default a consent sheet appears before anything leaves the device, showing the request that would be sent and its estimated size, with Always Allow and Just Once. After Always Allow, later answers are sent without asking.\n- **Illustrate uses it for pictures.** Up to 1,000 characters of the answer and a few words picked from them go to Apple's Image Playground, which makes the picture on Private Cloud Compute, under the same permission.\n- **You can switch it off.** Pin routing to On-Device in Settings, and every answer stays here and the sheet never appears. Illustrate then says why it can't run.\n- **Every answer names its route.** Expand the metrics bar to see whether it ran on the device or on Private Cloud Compute.\n- **Speed.** Measured on an iPhone with the A18 Pro, roughly 86 tokens per second from Private Cloud Compute, against 27 on the device.\n\nOn a system older than 27, every answer and picture is made on this device."
        : "## When does Private Cloud Compute arrive?\n\n**Not in this build.** Support is built into the app and is compiled out of App Store builds by the toolchain they use, so every answer today is produced on this device, and the metrics bar under each answer will say so. It arrives with iOS and macOS 27.\n\nWhen it is enabled, this is what changes:\n\n- **Nothing is sent without asking.** A consent sheet appears before anything leaves the device, showing the request that would be sent and its estimated size, with Always Allow and Just Once.\n- **Routing becomes a choice the app can make** for questions that need more than the device can give: complex multi-step reasoning across several files, synthesis that exceeds the on-device token budget, or Deep Think and Maximum runs with heavy context.\n- **Every answer still names its route.** Expand the metrics bar to see whether it ran on the device or on Private Cloud Compute.\n- **Speed.** Measured on a local build with the iOS 27 toolchain, an iPhone with the A18 Pro received roughly 86 tokens per second from Private Cloud Compute, against 27 on the device."

    /// PCC guide, privacy summary lines two and three.
    static let privacyLines: String = compiledIn
        ? "- Storage, indexing, retrieval and answer checking are local. The writing step is local unless you allow Private Cloud Compute. With it picked in the model picker, Deep Think's and Maximum's working steps can go there too. On iOS, iPadOS and macOS 27, pictures from Illustrate are made there, if you allow it.\n- Private Cloud Compute is run by Apple. Apple says it keeps nothing after the request, and the app asks first unless you chose Always Allow."
        : "- Storage, indexing, retrieval and answering are local in this version.\n- Private Cloud Compute, when it arrives, is run by Apple. Apple says it keeps nothing after the request, and the app asks first."
}

/// Handles authoring and importing curated sample documents for a better first-run experience.
@MainActor
final class SampleDocumentManager {
    static let shared = SampleDocumentManager()

    private init() {}

    private let samples: [SampleDocumentDescriptor] = [
        SampleDocumentDescriptor(
            filename: "OpenIntelligence Product Guide",
            extension: "md",
            body: #"""
# OpenIntelligence Product Guide

## What makes OpenIntelligence different?

OpenIntelligence answers questions from your own documents. It uses Apple's models, and it has no server of its own.

Four things make it different from a general AI chat app:

1. **It answers from your library.** The app finds the relevant passages in your own files first, and writes the answer from those passages.
2. **It shows the evidence.** Every answer has source cards, filenames and excerpts, and a metrics bar that shows how the answer was produced. You can check the answer against them.
3. \#(SamplePCCCopy.productGuideBullet)
4. **It uses Apple's frameworks.** Foundation Models for language, Vision for text recognition, Speech for transcription, Core ML for embeddings and re-ranking, Accelerate and Metal for the vector math.

---

## What files can OpenIntelligence read?

- **Documents:** PDF, DOCX, XLSX, PPTX, Markdown, TXT, RTF, CSV, HTML, JSON, JSON Lines, XML, YAML
- **Code:** Swift, Python, JavaScript, TypeScript, Java, C, C++, C#, Go, Rust, Ruby, PHP, CSS, SQL, shell scripts, R, Kotlin, Dart, Lua, Perl, TOML, INI and more
- **Audio:** M4A, AAC, MP3, WAV, AIFF, CAF. Transcribed on the device, up to two hours per file.
- **Video:** MP4, M4V, MOV. The audio track is transcribed on the device, with the same two-hour limit.
- **Images:** JPEG, PNG, HEIC, HEIF, TIFF, GIF, BMP, WebP. Text is recognized with Vision.

**Convert these first:** Pages, Numbers and Keynote files, and the older DOC, XLS and PPT formats. The import review tells you so when you select one, and an iWork file that is imported anyway fails with a clear error rather than adding an empty document to your library. Export to PDF or to the modern Office format and import that.

If a file is in an older format, or it doesn't import well, export it to PDF and import that.

---

## How to add documents

- **The Add Documents button** opens the system file picker. You can select several files at once.
- **On the Mac, drag files or a folder from Finder** onto the Documents screen, anywhere but the row of libraries. A folder brings in the files inside it that the app can read, from the folders inside it too. Dropped files go through the same size and plan checks as picked ones.
- **In a chat,** the attachment button adds a file to the current library and to the conversation.
- **Paste.** The Documents screen has a Paste button for a copied file, a web address or text.
- **From another app on iPhone and iPad,** share a web page or text to OpenIntelligence, or send it files with "Open in".
- **On the Mac,** you can also drop a file on the app's icon.
- **Watch a folder (Pro and Lifetime).** In Library Settings, Watch a Folder keeps a library in step with a folder. New files in it import by themselves, and a changed file replaces the version it imported. Files you delete from the folder stay in the library, and your originals are never changed. On a Mac it checks every few minutes while the app is open. On iPhone and iPad it checks when you open the app.

---

## What happens during an import

An import is a pipeline, and each stage runs on your device:

1. **Parse.** The file is read into text and structure. Pages with no usable text layer, such as scans, go through Vision text recognition. Pages laid out in two columns are read column by column rather than straight across.
2. **Detect the language once.** The document's language is worked out from the text it already contains, and text recognition is told that language, so it doesn't guess on every page. A wrong guess corrects words against the wrong dictionary.
3. **Chunk.** The text is split into passages along headings and natural boundaries, so a citation can point at a readable section.
4. **Embed and index.** Each passage is embedded by a sentence model that runs on the device and written to the vector index, and the same text goes into a full-text keyword index. Both are searched on every question.

**Large PDFs checkpoint as they go.** A PDF over 10 MB commits its progress page by page. If you quit the app or it is interrupted mid-import, the import resumes from the last page it finished, and the resumed item shows how far it already got. Removing the item from the queue is the one thing that discards that progress. A text or JSON Lines file over 8 MB is imported the same way, a piece at a time.

**Audio and video** are transcribed with the system's on-device speech recognition. The recording never leaves the device.

---

## How answers stay grounded

OpenIntelligence doesn't put a whole document into one prompt. For every question it:

1. **Retrieves candidate passages** by meaning (vector similarity) and by exact words (keyword search), then merges the two lists.
2. **Re-ranks them** with a second model that reads the question and each passage together, and removes near-duplicates so the evidence covers more of the document.
3. **Packs the best evidence** into the model's context window.
4. **Generates the answer from that evidence**, not from the model's memory.
5. **Verifies the answer against the passages** as soon as it is written, and reports how each claim held up.
6. **Shows the sources**, so you can open the passage the answer came from.

A whole library doesn't fit in one prompt, so the model reads only the passages picked for the question.

---

## What kinds of questions is the app good at?

It works best when the answer is in a document you can open afterwards:

- "What file types does OpenIntelligence read?"
- "What happens if I quit while a large PDF is importing?"
- "What did this contract say about termination?"
- "Which section of this report explains the rollout model?"
- "Summarize the risks in this proposal and cite the sources."

It works worst on questions your library says nothing about. If the library is empty or a search finds nothing, the app says so and doesn't answer from the model's own knowledge. A greeting or a question to the app itself, such as "What can you do?", still gets a reply. When the evidence is thin, the answer is meant to say that too.

---

## Reading an answer

- **Source cards and citations** open the passage in its document, highlighted, with a line saying whether it was found word for word, found in part, or not found. A PDF opens at its page, and any other file shows the text the app read from it. This shows the words are in your document. Whether the answer read them correctly is yours to check.
- **The metrics bar** expands to show \#(SamplePCCCopy.routeFragment), the token budget it used against the model's window, the execution steps that ran, and the passages that were retrieved.
- **Fact Check** under the answer lists each claim with its verification verdict. **Response details** show the first three.
- **The Silicon HUD** is a small floating readout of the work on the CPU, GPU and Neural Engine. The CPU figure is measured from the system. The GPU and Neural Engine figures show the work the app has started, because Apple doesn't report their load. It is on iPhone and iPad only, is off on a new install, is switched on with Telemetry HUD in Settings, General, under Appearance, and can be dragged anywhere. On the iPhones and iPads it has a board layout for, it sits over the place where that silicon physically is. On a model without a layout, it floats on its own.

---

## Plans

### Free
- 5 documents
- 1 library
- Questions answered from your documents, with sources
- All three quality modes, with Maximum limited to three runs a day. A run is counted when its answer arrives.

### Pro Monthly / Annual
- Maximum mode with no daily cap
- Up to 1,000 documents
- Up to 10 libraries
- Watched folders that import new files

### Lifetime
- Maximum mode with no daily cap
- Unlimited documents
- Up to 20 libraries
- Watched folders that import new files
- One payment, no renewal

The model is the same in every plan: Apple Intelligence on your device, Deep Think, and Private Cloud Compute after you approve what is sent. The plans differ in how much you can keep and how often you can run Maximum.
"""#
        ),
        SampleDocumentDescriptor(
            filename: "RAG Technical Architecture",
            extension: "md",
            body: #"""
# RAG Technical Architecture

## Where the work runs

Every stage of OpenIntelligence can run on your device: parsing, text recognition, chunking, embedding, indexing, retrieval, re-ranking, packing, generation and verification.

- **Answer generation** uses Apple's on-device Foundation Model through the FoundationModels framework. Measured on an iPhone with the A18 Pro: roughly 27 tokens per second, with 2.2 to 3.2 seconds before the first token appears. The app asks the system for the model's context window every time, because it differs by device and system version: Apple's technote documents 4,096 tokens, and its developer guide gives 4K to 8K for AFM 3 Core and 8K for AFM 3 Core Advanced, the larger on-device model. The system picks which one a device runs. In November 2026 an iPhone 16 Pro Max on AFM 3 Core reported 4,096 on iOS 27.0.1 and 8,192 on iOS 27.2.1, and an M3 Pro Mac on macOS 27, which runs AFM 3 Core Advanced, reported 8,192.
\#(SamplePCCCopy.architectureStatus)

---

## Why retrieval matters

A whole manual doesn't fit in a window of 4,096 or 8,192 tokens, and the part that does fit surrounds the sentence you need with text you don't. Retrieval-augmented generation finds the few passages that answer the question and gives the model only those.

---

## The pipeline

### 1. Parse
Each format has its own reader. Scanned pages go through Vision's document recognition, which on iOS and macOS 26 returns text with its layout, so two-column pages are read column by column. The document's language is detected once from its own text and passed to the recognizer, so it doesn't guess on every page.

### 2. Chunk
Text is split into passages along headings and natural boundaries, and every passage remembers the document, page and character range it came from so a citation can be exact.

### 3. Embed
Each passage becomes a semantic vector using IBM's granite-embedding-small-english-r2 sentence model (all-MiniLM-L6-v2 through 5.7). It runs through Core ML on iPhone, iPad and Mac, and Core ML decides on each device whether the Neural Engine, the GPU or the CPU runs it. Query embeddings use the same model.

### 4. Store
Vectors live in a memory-mapped file. Similarity search runs through Accelerate's vDSP routines on the CPU. With Compute Profile on Performance or Full Power, a library of 1,000 passages or more is searched with a Metal compute shader on the GPU instead. The keyword index is SQLite FTS5.

### 5. Hybrid search
The vector search and the BM25 keyword search run independently on every question and are merged by reciprocal rank fusion, so a passage that only one of them found still gets a score. Identifiers, part numbers and exact phrases come through the keyword search, and paraphrases come through the vector search.

### 6. Re-rank and diversify
The merged candidates are re-scored by a cross-encoder, IBM's granite-embedding-reranker-english-r2 model run through Core ML, which reads the question and each passage together instead of comparing two vectors. Maximal marginal relevance then removes near-duplicates, so the evidence doesn't repeat one paragraph.

### 7. Pack
The top passages are selected and trimmed to fit the device's window alongside the instructions, the question and room for the answer.

### 8. Generate and verify
The answer is generated from the packed evidence. Verification gates then check the answer's claims against the passages, and each claim's verdict is shown in Fact Check under the answer. Every mode runs the gates. In Standard, an answer that fails them can be withheld. In Deep Think and Maximum they label the answer.

---

## Quality modes

All three modes run the full pipeline above, including cross-encoder re-ranking, duplicate removal and verification. In every mode, searching, ranking and checking happen on the device. What they change is how much evidence is gathered and how hard the app works on it.

- **Standard.** One retrieval pass. 30 candidate passages, a similarity floor of 0.28, no query expansion, and the surrounding passages of each hit included for context. Verification confidence threshold 0.50. The fastest of the three, for lookups and direct questions.
- **Deep Think.** A multi-step research loop run by an agentic orchestrator. It searches up to 5 phrasings of the question, then Apple's model reads the passages it found over up to 8 sessions, each starting from the findings so far. When part of the question is still uncovered, it can search again. For synthesis across documents and questions with several parts.
- **Maximum.** The same loop taken further: after a good search, up to 50 sessions read the passages found, and it stops sooner when its findings stop changing. Free has three Maximum runs a day, and Pro and Lifetime have no daily cap.

---

## Seeing the work

Two places show what happened.

**Under each answer** is the metrics bar. Expand it for the route the query took, the token budget it used against the active window, the execution steps that ran, and the passages it retrieved. Fact Check lists every claim with its verification verdict, and Response details show the first three.

**The Silicon HUD** is the small floating readout of the work on the CPU, GPU and Neural Engine. The CPU figure is measured from the system. The GPU and Neural Engine figures show the work the app has started, because Apple doesn't report their load. It is on iPhone and iPad only, is off on a new install, is switched on with Telemetry HUD in Settings, General, under Appearance, and can be dragged anywhere. On the iPhones and iPads it has a board layout for, it sits over the place where that silicon physically is. On a model without a layout, it floats on its own.
"""#
        ),
        SampleDocumentDescriptor(
            filename: "Apple Intelligence & Private Cloud Compute",
            extension: "md",
            body: #"""
# Apple Intelligence and Private Cloud Compute

## What role does Apple Intelligence play in OpenIntelligence?

OpenIntelligence is built on the FoundationModels framework that ships with iOS and macOS 26, which gives apps direct access to the on-device model behind Apple Intelligence. Around it the app uses Vision for text recognition, Speech for transcription, Core ML for embeddings and re-ranking, and Accelerate and Metal for vector math. No third-party AI service is used.

The app has no server of its own.

---

## What stays on the device?

\#(SamplePCCCopy.staysOnDeviceIntro)

- document parsing and text recognition
- chunking and indexing
- semantic and keyword retrieval
- embedding through Core ML, on the Neural Engine, the GPU or the CPU, and vector math through Accelerate on the CPU, with Metal for a library of 1,000 passages or more when Compute Profile is on Performance or Full Power
- evidence packing
\#(SamplePCCCopy.staysOnDeviceGeneration)
- verification of the answer against the evidence

None of this needs a connection, so it works in airplane mode.

---

## What is Private Cloud Compute?

Private Cloud Compute is Apple's server-side inference for Apple Intelligence. It runs on Apple silicon servers. What Apple says about it:

- No data retention after the request completes
- End-to-end encryption between the device and the server
- No access for the developer, and no access for Apple, to your request or its answer
- Independent verifiability of the server software

For OpenIntelligence it's the same steps with a larger context window, for long questions with a lot of evidence.

---

\#(SamplePCCCopy.availabilitySection)

---

## Why this is different from a normal cloud AI product

OpenIntelligence doesn't send your documents to a server of its own, because it doesn't have one.

1. Document handling, indexing, retrieval and verification are local.
2. The model that writes the answers is Apple's, through the FoundationModels framework.
3. Private Cloud Compute is run by Apple, and the app uses it only with your permission. No third-party API is used.
4. An answer from your documents cites the passages it used.

---

## Privacy summary

- The app has no server of its own.
\#(SamplePCCCopy.privacyLines)
- Your documents aren't used to train a model.
"""#
        ),
    ]

    /// Total number of sample documents.
    var sampleCount: Int { samples.count }

    /// Whether a document of this name is one of the guides, including a numbered copy (5.8): what the plan's
    /// document limit leaves out.
    func isGuide(filename: String) -> Bool {
        samples.contains { $0.matchesStoredCopy(filename) }
    }

    /// The library to open for the guides when none of them is missing, which is when `importSamples` has nothing to do,
    /// or nil. The same copies count as there: any in a library that wasn't deleted.
    func libraryWithEveryGuide(in ragService: RAGService) -> UUID? {
        guard everyGuideIsRecorded(in: ragService) else { return nil }
        return Self.existingGuideLibrary(
            storedIn: guideRecords(in: ragService).map(\.containerId),
            liveLibraries: ragService.containerService.containers.map(\.id))
    }

    /// Whether `importSamples` would find nothing to import, in a library listed here or in one that isn't yet.
    func everyGuideIsRecorded(in ragService: RAGService) -> Bool {
        let guides = guideRecords(in: ragService)
        return samples.allSatisfy { sample in guides.contains { sample.matchesStoredCopy($0.filename) } }
    }

    private func guideRecords(in ragService: RAGService) -> [Document] {
        let deleted = ContainerService.deletedContainerIds()
        return ragService.documents.filter { document in
            isGuide(filename: document.filename) && document.containerId.map { !deleted.contains($0) } ?? true
        }
    }

    /// Each sample's text by the name it is listed under. A test reads it to check that the
    /// hand-written questions for the samples still name headings these guides have.
    var sampleBodiesByName: [String: String] {
        Dictionary(uniqueKeysWithValues: samples.map { ($0.filename, $0.body) })
    }

    /// Writes curated samples to disk and ingests them into the active RAG pipeline.
    /// Uses `.onboarding` context to prevent self-tuning rebuilds during initial setup.
    /// Now uses the ingestion queue so UI can observe progress via `ragService.ingestionItems`.
    /// - Parameter containerId: library to import into. `nil` uses the active library,
    ///   which is correct when the user pressed the button. The automatic refresh passes
    ///   an explicit id instead, because it fires on whatever screen the user happens to
    ///   be on and must not deposit samples into a library they were merely looking at.
    func importSamples(
        into ragService: RAGService,
        containerId: UUID? = nil,
        onProgress: ((Int, Int, String) -> Void)? = nil
    ) async throws {
        // Suppress reembed kicks during the entire batch import
        await MainActor.run { ragService.beginOnboardingBatch() }

        let allURLs = try writeSamplesToDocumentsDirectory()

        // Skip samples already in the library.
        //
        // `RAGService` does have a duplicate check, but it compares the *managed* storage
        // path and cannot fire here: importing copies the file into managed storage first,
        // and `WorkspaceSyncService` uniquifies that copy against existing files by
        // appending "-2", "-3" and so on. By the time the check runs, the path no longer
        // matches the stored one, so the sample is admitted as a new document. That was
        // invisible until onboarding became replayable; replaying three times produced
        // nine sample documents, named `OpenIntelligence-Product-Guide-2.md` and upward.
        //
        // Matching on filename rather than hash is deliberate: these three files are
        // written by this app from string literals, so the name is a reliable identity,
        // and a user who renamed one should keep their copy rather than have it doubled.
        // A copy in a library deleted on this device doesn't count (5.8): it is not a copy anyone can ask, and counting
        // it skipped the guide. One in a library not listed yet still counts, since it may be arriving from iCloud and
        // importing beside it would make a second copy.
        let existingNames = await MainActor.run { () -> Set<String> in
            let deleted = ContainerService.deletedContainerIds()
            return Set(
                ragService.documents.filter { document in document.containerId.map { !deleted.contains($0) } ?? true }
                    .map { $0.filename })
        }
        let urls = allURLs.filter { url in
            guard let sample = samples.first(where: { $0.storageFilename == url.lastPathComponent }) else {
                return !existingNames.contains(url.lastPathComponent)
            }
            return !existingNames.contains(where: { sample.matchesStoredCopy($0) })
        }

        guard !urls.isEmpty else {
            onProgress?(allURLs.count, allURLs.count, "Already imported")
            await MainActor.run { ragService.clearPendingReembeds() }
            return
        }

        // Into the guide library unless a caller named one (5.8): it counts toward neither of the plan's limits, and
        // it is opened, so the starter questions are about what was just imported.
        //
        // Someone who imported the guides before 5.8 has some in General already. A replay then puts any missing one
        // beside them, so the guides stay together and no near-empty guide library is made (found 2026-11-03).
        let target = await MainActor.run { () -> UUID in
            if let containerId { return containerId }
            let services = ragService.containerService
            // A guide in a library that still exists (5.8). Through the first 5.8 builds the first guide record was
            // taken whatever its library, and a deleted library's leftover named a library `resolveImportLibrary` sent
            // to the open one (deleted BDB0BCA5 on the owner's Mac: General on 2026-11-14, Library 4 on 2026-11-18).
            if let existing = Self.existingGuideLibrary(
                storedIn: ragService.documents.filter { self.isGuide(filename: $0.filename) }.map(\.containerId),
                liveLibraries: services.containers.map(\.id))
            {
                return existing
            }
            let guide = services.ensureGuideLibrary()
            ragService.containerService.setActive(guide)
            return guide
        }

        // Use queue-based ingestion so ragService.ingestionItems gets populated
        // This allows the UI to observe real-time pipeline stage updates
        let result = await ragService.ingestDocuments(
            urls,
            context: .onboarding,
            containerId: target
        )

        // Stamp what was ingested. Without this a fresh install would immediately report
        // its brand-new samples as stale, because no hash would have been recorded.
        recordImportedHashes(for: samples)

        // Report final progress
        onProgress?(urls.count, urls.count, "Complete")

        // If any documents failed, throw an error
        if result.failureCount > 0 {
            throw NSError(
                domain: "SampleDocumentManager",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to import \(result.failureCount) sample(s)"]
            )
        }

        // Clear any pending reembed operations that may have been queued during import
        await MainActor.run { ragService.clearPendingReembeds() }
    }

    /// Persists each sample document in the app's Documents directory (permanent storage).
    // MARK: - Keeping imported samples current

    /// UserDefaults key holding the content hash last ingested for a given sample.
    private func importedHashKey(for sample: SampleDocumentDescriptor) -> String {
        "samples.importedHash.\(sample.storageFilename)"
    }

    /// Samples whose shipped text differs from what is actually sitting in the library.
    ///
    /// This exists because editing a sample's Swift literal updates the file on disk but
    /// does nothing to a library that already ingested the old text: the chunks and
    /// vectors are built at import time. Between v4.9 and v5.0 the samples were corrected
    /// in five places — they claimed Pages/Numbers/Keynote support the app does not have,
    /// attributed embedding to the wrong framework, and documented a "Telemetry HUD"
    /// screen that does not exist. Anyone who onboarded before v5.0 is still being told
    /// those things by their own library, and being told them as sourced fact.
    func staleImportedSamples(in ragService: RAGService) -> [SampleDocumentDescriptor] {
        let defaults = UserDefaults.standard
        let importedNames = Set(ragService.documents.map(\.filename))

        return samples.filter { sample in
            // Only offer to refresh a sample the user actually has. Never re-add one
            // they deleted on purpose.
            guard importedNames.contains(where: { sample.matchesStoredCopy($0) }) else { return false }
            let recorded = defaults.string(forKey: importedHashKey(for: sample))
            return recorded != sample.contentHash
        }
    }

    /// Records what was ingested, so a later build can tell whether it has drifted.
    private func recordImportedHashes(for descriptors: [SampleDocumentDescriptor]) {
        let defaults = UserDefaults.standard
        for sample in descriptors {
            defaults.set(sample.contentHash, forKey: importedHashKey(for: sample))
        }
    }

    /// Replaces stale sample documents in place.
    ///
    /// Removes the old document first and then re-imports, rather than importing
    /// alongside. Managed storage uniquifies a colliding filename by appending `-2`
    /// (`WorkspaceSyncService`, counter starting at 2), and that rename happens *before*
    /// the duplicate check compares paths — so importing over the top produces
    /// "OpenIntelligence-Product-Guide-2.md" sitting next to the original rather than
    /// replacing it.
    ///
    /// - Returns: the display names refreshed, for the notice shown to the user.
    /// The numbered copies to delete: a `<stem>-<digits>` copy of a sample whose canonical file is
    /// also present. A lone numbered copy is kept, since it is the only copy the user has, and
    /// `SuggestedQuestionsService.sampleIdentity` treats it as the sample anyway. Pure, so tested.
    nonisolated static func numberedCopiesToRemove(existingFilenames: [String], samples: [SampleDocumentDescriptor]) -> [String] {
        let existing = Set(existingFilenames)
        var doomed: [String] = []
        for sample in samples where existing.contains(sample.storageFilename) {
            doomed.append(contentsOf: existingFilenames.filter { $0 != sample.storageFilename && sample.matchesStoredCopy($0) })
        }
        return doomed
    }

    /// Removes numbered sample copies that sit beside their canonical file.
    ///
    /// `refreshStaleSamples` only ever ran this cleanup for samples whose *content* was stale, so
    /// a copy left by an earlier refresh survived once the content was current; a library at five
    /// documents for three samples on 2026-09-14 was that. This runs on every refresh pass.
    @discardableResult
    func removeNumberedSampleCopies(in ragService: RAGService) async -> [String] {
        let filenames = await MainActor.run { ragService.documents.map(\.filename) }
        let doomedNames = Set(Self.numberedCopiesToRemove(existingFilenames: filenames, samples: samples))
        guard !doomedNames.isEmpty else { return [] }
        let doomed = await MainActor.run { ragService.documents.filter { doomedNames.contains($0.filename) } }
        var removed: [String] = []
        for document in doomed {
            do {
                try await ragService.removeDocument(document)
                removed.append(document.filename)
            } catch {
                Log.error(
                    "[SampleDocumentManager] Could not remove duplicate sample copy '\(document.filename)': \(error.localizedDescription)",
                    category: .ingestion
                )
            }
        }
        if !removed.isEmpty {
            Log.info("[SampleDocumentManager] Removed \(removed.count) numbered sample copies: \(removed.joined(separator: ", "))", category: .ingestion)
        }
        return removed
    }

    /// The library refreshed samples go back into: the first one a stale copy sits in that still exists, else the
    /// default library (`liveLibraries.first`, General). A record left behind by a deleted library is removed with the
    /// rest, and its id must not be the target: through the first 5.8 builds `resolveImportLibrary` replaced an unknown id
    /// with the open library, which on 2026-11-18 put the owner's three guides in Library 4 and left General empty (it
    /// now refuses the import instead).
    nonisolated static func refreshTarget(storedIn libraries: [UUID?], liveLibraries: [UUID]) -> UUID? {
        let live = Set(liveLibraries)
        return libraries.compactMap { $0 }.first(where: live.contains) ?? liveLibraries.first
    }

    /// The library guides already sit in that a replay adds the missing ones to (5.8): the first of `libraries` that
    /// still exists, a record with no library counting as the default one (`liveLibraries.first`), or nil when every
    /// guide sits in a library that is gone, which sends the guides to the guide library.
    nonisolated static func existingGuideLibrary(storedIn libraries: [UUID?], liveLibraries: [UUID]) -> UUID? {
        let live = Set(liveLibraries)
        for library in libraries {
            guard let library else { return liveLibraries.first }
            if live.contains(library) { return library }
        }
        return nil
    }

    /// Where the guides go back in when the guide library or one of its guides is missing, or nil when nothing is
    /// (5.8, 2026-11-18). The guide library is a permanent part of the app for every person: it can't be deleted
    /// (`ContainerService.mayDelete`) and its guides can't be removed (`RAGService.isProtectedGuideDocument`), but a
    /// device may have lost it before that, as the owner's did by Delete Library. A guide still in a library of the
    /// person's own (imported before 5.8, in General) counts as present, so it is not copied a second time.
    nonisolated static func guideRestoreTarget(
        guideLibrary: UUID?, guidesPresent: Int, guideCount: Int
    ) -> GuideRestore? {
        guard guidesPresent < guideCount else { return nil }
        return guideLibrary.map(GuideRestore.into) ?? (guidesPresent == 0 ? .makeLibrary : nil)
    }

    enum GuideRestore: Equatable {
        case into(UUID)
        case makeLibrary
    }

    /// Set while a restore runs, so two screens appearing at once (two Mac windows) don't both import.
    @MainActor private static var restoring = false

    /// Puts the guide library and its guides back when either is missing (`guideRestoreTarget`), without opening it.
    /// Only once the documents are read from disk (before that every guide looks missing), and not in UI test or
    /// screenshot runs, which set up their own libraries.
    func restoreGuideLibraryIfMissing(in ragService: RAGService) async {
        let target = await MainActor.run { () -> UUID? in
            guard ragService.hasLoadedDocumentsFromDisk, !Self.restoring, !ScreenshotMockLLMService.isScreenshotMode,
                !ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--uitest") })
            else { return nil }
            let services = ragService.containerService
            let live = Set(services.containers.map(\.id))
            let present = samples.filter { sample in
                ragService.documents.contains { document in
                    sample.matchesStoredCopy(document.filename) && (document.containerId.map(live.contains) ?? true)
                }
            }.count
            let target: UUID?
            switch Self.guideRestoreTarget(guideLibrary: services.guideLibraryId, guidesPresent: present, guideCount: samples.count) {
            case .into(let id): target = id
            case .makeLibrary: target = services.ensureGuideLibrary()
            case nil: target = nil
            }
            if target != nil { Self.restoring = true }
            return target
        }
        guard let target else { return }
        defer { Task { @MainActor in Self.restoring = false } }
        VerificationJournal.record("guide.restore", ["library": VerificationJournal.anon(target)])
        do {
            try await importSamples(into: ragService, containerId: target)
        } catch {
            Log.error("[SampleDocumentManager] Restoring the guide library failed: \(error.localizedDescription)", category: .ingestion)
        }
    }

    @discardableResult
    func refreshStaleSamples(in ragService: RAGService) async -> [String] {
        await restoreGuideLibraryIfMissing(in: ragService)
        await removeNumberedSampleCopies(in: ragService)
        let stale = staleImportedSamples(in: ragService)
        guard !stale.isEmpty else { return [] }

        // Match numbered copies as well, not just the canonical name — otherwise a stray
        // `…-2.md` from an earlier refresh survives this pass and the re-import below adds
        // a fresh canonical copy beside it, which is exactly how a library reaches five
        // documents for three samples.
        let doomed = ragService.documents.filter { document in
            stale.contains { $0.matchesStoredCopy(document.filename) }
        }

        // Put them back where they were, never into whatever library is on screen.
        //
        // `ragService.documents` spans every container, so the samples are found no
        // matter which library is selected — but `enqueueDocuments` stamps the *active*
        // container onto each item. Opening Documents with "Library 2" selected would
        // therefore delete the samples from General and re-import them into Library 2.
        //
        // A document with a `nil` containerId belongs to the default library, which is
        // the same rule `documentsForContainer` applies, so `nil` resolves to
        // `containers.first` rather than to the active one.
        let targetContainerId = Self.refreshTarget(
            storedIn: doomed.map(\.containerId),
            liveLibraries: ragService.containerService.containers.map(\.id))

        for document in doomed {
            do {
                try await ragService.removeDocument(document)
            } catch {
                Log.error(
                    "[SampleDocumentManager] Could not remove stale sample '\(document.filename)': \(error.localizedDescription)",
                    category: .ingestion
                )
                return []
            }
        }

        do {
            try await importSamples(into: ragService, containerId: targetContainerId)
            recordImportedHashes(for: stale)
            return stale.map(\.filename)
        } catch {
            Log.error(
                "[SampleDocumentManager] Re-import of refreshed samples failed: \(error.localizedDescription)",
                category: .ingestion
            )
            return []
        }
    }

    private func writeSamplesToDocumentsDirectory() throws -> [URL] {
        guard let documentsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            throw NSError(domain: "SampleDocumentManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Documents directory unavailable"])
        }
        let samplesDir = documentsDir.appendingPathComponent("SampleDocuments", isDirectory: true)

        try FileManager.default.createDirectory(at: samplesDir, withIntermediateDirectories: true)

        var urls: [URL] = []

        for sample in samples {
            let filename = sample.filename.replacingOccurrences(of: " ", with: "-")
            let fileURL = samplesDir
                .appendingPathComponent(filename)
                .appendingPathExtension(sample.extension)

            let existingBody = try? String(contentsOf: fileURL, encoding: .utf8)
            if existingBody != sample.body {
                try sample.body.write(to: fileURL, atomically: true, encoding: .utf8)
            }
            urls.append(fileURL)
        }

        return urls
    }
}
