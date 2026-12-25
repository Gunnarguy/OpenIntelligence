# Apple Intelligence Models & Specs

Notes from Apple's documentation for the Foundation Models framework on iOS, iPadOS and macOS 26 and 27: token limits, sessions, tools, guided generation, safety and errors. They were written in June 2026. The parts about OpenIntelligence were checked against 5.9's code on 2026-12-24. How the app picks a model is in [Privacy and Routing](../PRIVACY_AND_ROUTING.md), and its own limits are in [Hard Limits](./HARD_LIMITS.md).

> **Source**: Apple Developer Documentation for iOS and macOS 26.0 and 27.0
> **Apple's part written**: June 14, 2026
> **Tech Note**: [TN3193: Managing the on-device foundation model's context window](https://developer.apple.com/documentation/Technotes/tn3193-managing-the-on-device-foundation-model-s-context-window)

---

## How OpenIntelligence 5.9 uses it

- `AppleFoundationLLMService.swift` and `FoundationModelSessionFactory.swift` make the sessions, on `SystemLanguageModel.default` or `PrivateCloudComputeLanguageModel()`.
- `ModelResolutionService.swift` keeps track of which model is answering, the device's or Private Cloud Compute (PCC), for the screens that show it.
- `RAGService` sizes a plan's on-device and PCC budgets from the window sizes the SDK reports at run time, through `LiveFoundationModelCapabilityProvider`. When a question might go to PCC, the step that gathers its evidence uses the app's fixed `32768` (`FoundationModelTokenBudget.contextSize`). `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+Generation.swift makePostRetrievalModelPlan; RAGService+QueryPipeline.swift:532-541; FoundationModelCapabilityProvider.swift; FoundationModelTokenBudget.swift contextSize]`
- Vectors come from a Core ML copy of IBM's `granite-embedding-small-english-r2`, in every library since 5.8. `AppleFMEmbeddingProvider.swift` is an unfinished stub, and Apple's framework has no public embedding call for it to use. `[evidence_level: code_verified, confidence: exact for the default, evidence_source: EmbeddingService.swift forProvider; CoreMLSentenceEmbeddingProvider.swift modelRevision]`

### API Differences: iOS 26 and iOS 27

| Area | iOS and macOS 26 | iOS and macOS 27 | In the app |
| :--- | :--- | :--- | :--- |
| **Running a local model** | Core ML, with `.mlpackage` files. | Adds Core AI, with `.aimodel` files. | The embedder and the reranker run on Core ML on both. The Core AI copy of the embedder was retired in 5.8, and `EmbeddingService.forProvider` opens a library made with it on Core ML. |
| **Generation options** | The `GenerationOptions` initializer takes `sampling`. | The parameter is called `samplingMode`. | `AppleFoundationLLMService.swift`, under `#if compiler(>=6.4)`. |
| **Transcript entries** | `.instructions`, `.prompt`, `.response`, `.toolCalls` and `.toolOutput`. | Adds `.reasoning`, for the model's thinking steps. | `FoundationModelTokenBudget.swift` and `AppleFoundationLLMService.swift`, under `#if compiler(>=6.4)`. |
| **Session profiles** | A change of instructions or tools needs a new `LanguageModelSession`. | Dynamic Profiles change them inside a session. | Not used. `FoundationModelDynamicProfileRegistry.swift` has a similar name and only picks generation settings by the kind of question, when Adaptive Profiles is turned on in Settings. |
| **App Intents** | Intents with plain parameters, and entities. | Adds more for entities. | `OIDocumentEntity.swift` and `OILibraryEntity.swift` are the entities Siri, Shortcuts and Spotlight see. |

Related docs:

- [Apple Intelligence and Foundation Models Research](../Research/APPLE_INTELLIGENCE_AND_FOUNDATION_MODELS.md)
- [Hard Limits](./HARD_LIMITS.md)

---

## Table of Contents

1. [Context Window Limit](#context-window-limit)
2. [Token Economics](#token-economics)
3. [LanguageModelSession](#languagemodelsession)
4. [Tool Calling](#tool-calling)
5. [Guided Generation (@Generable)](#guided-generation-generable)
6. [Content Tagging Use Case](#content-tagging-use-case)
7. [Safety & Guardrails](#safety--guardrails)
8. [Prompting Best Practices](#prompting-best-practices)
9. [RAG Integration (Apple's Recommendation)](#rag-integration-apples-recommendation)
10. [Performance Optimization](#performance-optimization)
11. [Error Handling](#error-handling)

---

## Context Window Limit

### On-Device vs. Private Cloud Compute (PCC)

The framework has two models an app can use, the second only on iOS, iPadOS and macOS 27 or later:

*   **On-Device (`SystemLanguageModel.default`)**: The window is what the SDK reports in `SystemLanguageModel.default.contextSize`, and the app uses **4,096 tokens** if it has never read a size (`FoundationModelTokenBudget.contextSize`). It works with no network.
*   **Private Cloud Compute (`PrivateCloudComputeLanguageModel`)**: Apple documents a **32K-token** window, and the sample code in WWDC26 session 319 gives `contextSize` as 32768. The SDK reports it only through an async `contextSize`. The `32768` in the app is a fallback and not something it measured. The app decides after retrieval. Under Hybrid it picks PCC when the prompt and evidence fit the window PCC reports, and either the evidence is too big for the device's window or a Deep Think or Maximum answer draws on more than one document. `[evidence_level: code_verified, confidence: exact, evidence_source: ModelExecutionPlanner.swift makePlan; RAGService+Generation.swift makePostRetrievalModelPlan]`

`PrivateCloudComputeLanguageModel` is `@available(iOS 27.0, macOS 27.0, visionOS 27.0, watchOS 27.0, *)`. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModels.swiftinterface:43-45,131-137 in the iPhoneOS SDK of Xcode 27.0 (27A266a); FoundationModelTokenBudget.swift contextSize]` `[evidence_level: documented, confidence: high, evidence_source: https://developer.apple.com/documentation/foundationmodels/adding-server-side-intelligence-with-private-cloud-compute and https://developer.apple.com/videos/play/wwdc2026/319/ (code at 5:58), both fetched 2026-09-29]` For the value the app receives on a device: `[evidence_level: unverified, confidence: low, evidence_source: HARD_LIMITS.md records the figure as not measured, and no device reading of PrivateCloudComputeLanguageModel.contextSize is recorded there]`

Everything in a session uses tokens:

| Component                                    | Token Impact |
| -------------------------------------------- | ------------ |
| Instructions                                 | Yes          |
| All prompts (multi-turn)                     | Yes          |
| All model responses                          | Yes          |
| Tool schemas (name, description, parameters) | Yes          |
| Generable type schemas                       | Yes          |
| @Guide descriptions                          | Yes          |

### Character-to-Token Ratio

| Language                                  | Ratio            |
| ----------------------------------------- | ---------------- |
| English, Spanish, German (Latin alphabet) | ~3-4 chars/token |
| Chinese, Japanese, Korean                 | ~1 char/token    |

**For English**: 4096 tokens × 3.5 chars ≈ **14,336 characters** for a whole session.

---

## Token Economics

### Budget Allocation Strategy

One way to divide 4096 tokens:

```
┌─────────────────────────────────────────┐
│ Instructions:     ~200-400 tokens       │
│ Tool Schemas:     ~100-300 tokens (3-5) │
│ Generable Schema: ~50-100 tokens        │
│ User Prompt:      ~100-500 tokens       │
│ RAG Context:      ~1000-2000 tokens     │
│ Model Response:   ~500-1500 tokens      │
│ Buffer:           ~200 tokens           │
└─────────────────────────────────────────┘
```

### Token-Saving Strategies

1. **Short property names** in Generable types
2. **@Guide descriptions** only where they're needed
3. **3-5 tools maximum** with brief descriptions
4. **1-3 paragraph instructions** max
5. **Split complex tasks** across multiple sessions

---

## LanguageModelSession

### Basic Usage

```swift
import FoundationModels

// Check availability first
let model = SystemLanguageModel.default
guard case .available = model.availability else {
    // Handle unavailable: .deviceNotEligible, .appleIntelligenceNotEnabled, .modelNotReady
    return
}

// Create session with instructions
let instructions = """
    You are a helpful assistant. Keep responses concise.
    """
let session = LanguageModelSession(instructions: instructions)

// Generate response
let response = try await session.respond(to: "Hello")
```

### Availability States

```swift
switch model.availability {
case .available:
    // Ready to use
case .unavailable(.deviceNotEligible):
    // Device doesn't support Apple Intelligence
case .unavailable(.appleIntelligenceNotEnabled):
    // User hasn't enabled Apple Intelligence in Settings
case .unavailable(.modelNotReady):
    // Model is downloading or system is busy
case .unavailable(let other):
    // Unknown reason
}
```

### Session Properties

| Property       | Description                             |
| -------------- | --------------------------------------- |
| `isResponding` | Bool - check before sending new request |
| `transcript`   | Full history of interactions            |

### Transcript Rehydration

Save and restore sessions:

```swift
// Save transcript
let savedTranscript = session.transcript

// Later: restore session from transcript
let restoredSession = LanguageModelSession(
    model: .default,
    tools: myTools,
    transcript: savedTranscript
)
```

### Prewarming for Performance

```swift
// Preload model and optionally cache prompt prefix
session.prewarm(promptPrefix: "Given the following context...")
```

---

## Tool Calling

### Tool Protocol

```swift
protocol Tool: Sendable {
    associatedtype Arguments: ConvertibleFromGeneratedContent
    associatedtype Output: PromptRepresentable

    var name: String { get }
    var description: String { get }

    func call(arguments: Arguments) async throws -> Output
}
```

### Example Tool Implementation

```swift
struct FindContacts: Tool {
    let name = "findContacts"
    let description = "Find contacts by count"  // Keep SHORT

    @Generable
    struct Arguments {
        @Guide(description: "Number of contacts", .range(1...10))
        let count: Int
    }

    func call(arguments: Arguments) async throws -> [String] {
        // Fetch contacts...
        return ["Alice", "Bob"]
    }
}
```

### Tool Best Practices

| Do                                       | Don't                              |
| ---------------------------------------- | ---------------------------------- |
| 3-5 tools maximum                        | 10+ tools                          |
| Short descriptions (one phrase)          | Long explanatory descriptions      |
| Simple argument types                    | Complex nested structures          |
| Run essential tools BEFORE calling model | Always rely on model to call tools |

### Creating Session with Tools

```swift
let session = LanguageModelSession(
    model: .default,
    tools: [FindContacts(), GetWeather(), SearchDatabase()],
    instructions: "You can search contacts and check weather."
)
```

---

## Guided Generation (@Generable)

### Basic Generable Struct

```swift
@Generable(description: "Profile information")
struct Profile {
    var name: String

    @Guide(description: "Age in years", .range(0...120))
    var age: Int

    @Guide(description: "One sentence bio")
    var bio: String
}
```

### Generating Typed Responses

```swift
let response = try await session.respond(
    to: "Generate a profile for a software engineer",
    generating: Profile.self
)
// response.content is Profile, not String!
```

### Supported Types

- `String`, `Bool`, `Int`, `Float`, `Double`, `Decimal`
- `Array<T>` where T is Generable
- Nested Generable structs
- Enums (with or without associated values)

### Enum for Constrained Output

```swift
@Generable
enum Sentiment {
    case positive
    case negative
    case neutral
}

// Forces model to pick from exactly these options
let response = try await session.respond(
    to: "What's the sentiment of: 'I love this!'",
    generating: Sentiment.self
)
```

### Generation Guides

```swift
@Guide(description: "...", .range(1...10))        // Numeric range
@Guide(description: "...", .maximumCount(5))      // Array max length
@Guide(description: "...", .minimumCount(1))      // Array min length
```

### Reasoning Field Pattern

For a harder task, put a reasoning field **first**, so the model writes its reasoning before its answer:

```swift
@Generable
struct ReasonedAnswer {
    // MUST be first - lets model think before answering
    var reasoningSteps: String

    @Guide(description: "The final answer only")
    var answer: String
}
```

This is a general example. The app's own types for guided answers are `RAGAnswer` and `DirectRAGAnswer`, in `RAGStructuredResponse.swift`. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGStructuredResponse.swift:39 and :61]`

Prompt pattern:

```swift
let instructions = """
    1. Begin with a plan to solve this question.
    2. Show your reasoning steps.
    3. Deliver the final answer in `answer`.
    """
```

### Dynamic Schema (Runtime)

```swift
let schema = DynamicGenerationSchema(
    name: "Menu",
    properties: [
        DynamicGenerationSchema.Property(
            name: "dailySoup",
            schema: DynamicGenerationSchema(
                name: "dailySoup",
                anyOf: ["Tomato", "Chicken Noodle", "Clam Chowder"]
            )
        )
    ]
)

let genSchema = try GenerationSchema(root: schema, dependencies: [])
let response = try await session.respond(to: prompt, schema: genSchema)
```

---

## Content Tagging Use Case

A version of the model for sorting and tagging text:

```swift
let model = SystemLanguageModel(useCase: .contentTagging)
let session = LanguageModelSession(
    model: model,
    instructions: "Provide two tags for main topics."
)

@Generable
struct ContentTags {
    @Guide(description: "Main topics", .maximumCount(2))
    let topics: [String]

    @Guide(description: "Emotions detected", .maximumCount(3))
    let emotions: [String]
}

let response = try await session.respond(
    to: "We had a lovely picnic at the beach!",
    generating: ContentTags.self
)
// topics: ["outdoor activity", "beach"]
// emotions: ["joy", "relaxation"]
```

---

## Safety & Guardrails

### Built-in Safety Layers

1. **Model training**: the model is trained to handle sensitive topics carefully
2. **Guardrails**: they block harmful content (self-harm, violence, adult)

### Guardrail Violation Error

```swift
do {
    let response = try await session.respond(to: prompt)
} catch LanguageModelSession.GenerationError.guardrailViolation {
    // Input or output failed safety check
    // Show user-friendly message, offer to rephrase
}
```

### Model Refusal

For string responses, refusals start with "Sorry, I can't help with..."

For Generable responses:

```swift
do {
    let response = try await session.respond(to: prompt, generating: MyType.self)
} catch LanguageModelSession.GenerationError.refusal(let refusal, _) {
    if let message = try? await refusal.explanation {
        // Show explanation to user
    }
}
```

### Permissive Mode (For Sensitive Source Material)

```swift
// Allows reasoning about sensitive INPUT without triggering guardrails
let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
let session = LanguageModelSession(model: model)
```

**Note**: Only works for String responses, not Generable.

### App-Level Safety Strategies

1. **Fixed-choice prompts**: Safest - predefined options only
2. **Deny lists**: Block specific terms in input/output
3. **Instructions for safety**: "ALWAYS respond respectfully. If asked for harmful content, respond with 'Sorry, I can't do that.'"
4. **Output constraints**: Use Generable enums to limit possible outputs

---

## Prompting Best Practices

### Keep It Simple

| Do                                               | Don't                       |
| ------------------------------------------------ | --------------------------- |
| Single, well-defined goal                        | Multiple unrelated requests |
| Direct imperatives: "List", "Create", "Generate" | Passive voice, hedging      |
| 1-3 paragraphs max                               | Long rambling instructions  |
| "using three sentences"                          | Open-ended length           |

### Example: Good vs Bad

✅ **Good**:

```
Given a person's home-decor transactions, generate three relevant
categories starting with the most relevant.
```

❌ **Bad**:

```
The person's input contains their recent home-decor transaction history
along with their recent search history. The response should be a list of
existing categories of content the person might be interested in relevant
to their search and transactions, ordered so that the first categories in
the list are most relevant. For inspiration, the response should also
include new categories that spark creative ideas...
```

### Role & Persona

```swift
let instructions = """
    You are a senior software engineer who values mentoring.
    The person is a first-grade student.
    Respond in a friendly, encouraging tone.
    """
```

### Emphasis for Important Rules

Use UPPERCASE for critical instructions:

```swift
let instructions = """
    ALWAYS respond in a respectful way.
    You MUST decline harmful requests with 'Sorry, I can't do that.'
    NEVER include personal information in responses.
    """
```

### Conditional Logic: Code > Prompts

Instead of:

```
IF the guest is a bard, ask about music.
IF the guest is a soldier, ask about danger.
```

Do this:

```swift
let customGreeting = switch role {
case .bard: "Ask if they'll play music."
case .soldier: "Ask about recent dangers."
default: "Welcome the traveler."
}

let instructions = """
    You are an innkeeper. Greet the guest.
    \(customGreeting)
    """
```

### Few-Shot Prompting

Provide 2-15 simple examples:

```swift
let instructions = """
    Create an NPC customer. Examples:

    {name: "Thimblefoot", imageDescription: "A horse with rainbow mane",
     coffeeOrder: "Something refreshing and sweet."}
    {name: "Wise Fairy", imageDescription: "A blue glowing fairy",
     coffeeOrder: "Something simple and plant-based."}
    """
```

---

## RAG Integration (Apple's Recommendation)

> "Retrieval-Augmented Generation, or RAG, is a technique that combines a retrieval system (like a search engine or vector database) with a language model. If your use case has a large amount of information, notes, or documents you'd like the model to reference, you may have too much information to fit in the context window. Using RAG, you can dynamically fetch snippets of the relevant information when needed, and pass only the snippets to the model to stay within the context window."

### Apple's Recommended RAG Flow

1. **Chunking**: Split knowledge base into chunks
2. **Embedding**: Vectorize chunks (Apple suggests CoreML or NaturalLanguage framework)
3. **Storage**: Store in vector database
4. **Retrieval**: On query, vectorize query and find relevant chunks
5. **Generation**: Feed query + relevant chunks to model

### Key RAG Considerations

- **Chunk size**: Must fit within context budget (~1000-2000 tokens for RAG context)
- **Pre-retrieval**: Can run as tool call OR before calling model
- **Vectorization**: Can be heavy - consider pre-processing offline

---

## Performance Optimization

### Prewarming

```swift
// Load model into memory + optionally cache prompt prefix
session.prewarm(promptPrefix: "Based on the following documents...")
```

### Instruments Profiling

1. Xcode > Product > Profile
2. Select Blank template
3. Add "Foundation Models" instrument
4. Record and observe token consumption

### Response Time Factors

| Factor               | Impact               |
| -------------------- | -------------------- |
| Prompt length        | Longer = slower      |
| Response length      | Longer = slower      |
| Tool count           | More tools = slower  |
| Generable complexity | More fields = slower |

### Generation Options

```swift
let options = GenerationOptions(
    temperature: 1.0,        // Default. Higher = more creative
    maximumResponseTokens: 500  // Use sparingly - can cause truncation
)

let response = try await session.respond(
    to: prompt,
    options: options
)
```

---

## Error Handling

### Error Types

Version 27 deprecates `LanguageModelSession.GenerationError` in favor of `LanguageModelError`, whose cases include `contextSizeExceeded`, `guardrailViolation` and `refusal`. The examples on this page use the version 26 names. `[evidence_level: sdk_verified, confidence: exact, evidence_source: FoundationModels.swiftinterface in Xcode 27.0 (27A266a), GenerationError and LanguageModelError]`

```swift
enum LanguageModelSession.GenerationError {
    case exceededContextWindowSize(ContextOverflowInfo)
    case guardrailViolation(GuardrailInfo)
    case refusal(Refusal, PartialContent?)
}
```

### Context Window Overflow

```swift
do {
    let response = try await session.respond(to: prompt)
} catch LanguageModelSession.GenerationError.exceededContextWindowSize(let info) {
    // Create new session
    // Shorten prompts
    // Split task across sessions
}
```

### Recovery Strategy for Overflow

```swift
func newContextualSession(with originalSession: LanguageModelSession) -> LanguageModelSession {
    let allEntries = originalSession.transcript
    // Keep first and last entries for context
    let condensed = [allEntries.first, allEntries.last].compactMap { $0 }
    let condensedTranscript = Transcript(entries: condensed)
    var newSession = LanguageModelSession(transcript: condensedTranscript)
    newSession.prewarm()
    return newSession
}
```

### Feedback to Apple

```swift
let feedbackData = session.logFeedbackAttachment(
    sentiment: .negative,
    issues: [.incorrectResponse],
    desiredResponseText: "Expected output here"
)
// Submit via Feedback Assistant
```

---

## Public Repository Note

This page is about Apple's framework. How the app spends its tokens is in [Hard Limits](./HARD_LIMITS.md), and how it's built is in `Docs/CANONICAL_OPENINTELLIGENCE_SOURCE_OF_TRUTH.md` and `Docs/OPENINTELLIGENCE_ARCHITECTURE_ATLAS.md`.

---

## References

### Related OpenIntelligence Docs

- [Apple FM Tech Report 2025](./APPLE_FM_TECH_REPORT_2025.md): Apple's 2025 models, their compression and their benchmarks
- [Private Cloud Compute](./PRIVATE_CLOUD_COMPUTE.md): how Apple describes it, and what the app does with it
- [Hard Limits](./HARD_LIMITS.md): the app's token and size limits

### Apple Sources

- [Foundation Models Framework](https://developer.apple.com/documentation/foundationmodels)
- [TN3193: Managing Context Window](https://developer.apple.com/documentation/Technotes/tn3193-managing-the-on-device-foundation-model-s-context-window)
- [Generating Content Guide](https://developer.apple.com/documentation/foundationmodels/generating-content-and-performing-tasks-with-foundation-models)
- [Tool Protocol](https://developer.apple.com/documentation/foundationmodels/tool)
- [Guided Generation](https://developer.apple.com/documentation/foundationmodels/generating-swift-data-structures-with-guided-generation)
- [Safety Guide](https://developer.apple.com/documentation/foundationmodels/improving-the-safety-of-generative-model-output)
- [Prompting Guide](https://developer.apple.com/documentation/foundationmodels/prompting-an-on-device-foundation-model)
- [Content Tagging](https://developer.apple.com/documentation/foundationmodels/categorizing-and-organizing-data-with-content-tags)
- [WWDC25 Session 286: Meet the Foundation Models framework](https://developer.apple.com/videos/play/wwdc2025/286/)

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, June 2026 Repo Grounding, the embedder. NaturalLanguage is only a legacy fallback in 5.9 (`EmbeddingService.swift:172`).** `AppleFMEmbeddingProvider.swift` is not an active embedding provider. Current embeddings come from Core ML/Natural Language paths.
- **2026-12-24, API Differences, Local Embeddings (`EmbeddingService.swift:150-159`).** | **Local Embeddings** | Powered by **Core ML** (`CoreMLSentenceEmbeddingProvider`) using `.mlpackage` structures. | Powered by **Core AI** (`CoreAISentenceEmbeddingProvider`) using Silicon-native `.aimodel` structures. | Implemented via `#if canImport(CoreAI)` and `@available(iOS 27.0, macOS 27.0, *)` guards (fully integrated and registered). |
- **2026-12-24, API Differences, Session Profiles.** | **Session Profiles** | Rebuilds `LanguageModelSession` instances upon instruction or tool updates. | Unlocks **Dynamic Profiles** to hot-swap tools/instructions inside an active session. | Staged in `FoundationModelDynamicProfileRegistry.swift` with availability guards. |
- **2026-12-24, API Differences, App Intents. The entities are in use, not staged.** | **App Intents** | Classic Intents passing local settings state. | **Entity-Native App Intents** (`AppEntity`, `EntityQuery`) exposing Shortcuts AppEnums. | Staged in `OIDocumentEntity.swift` and `OILibraryEntity.swift`. |
- **2026-12-24, Public Repository Note. The token budgets and the architecture are documented in this repository.** This document is kept as an Apple-platform reference. OpenIntelligence-specific implementation notes, token budgeting strategy, optimization tasks, and internal architecture alignment are intentionally maintained outside the public repository.
- **2026-11-06, Reasoning Field Pattern, the note under the example.** (This is a generic sketch. The app's own `ReasonedAnswer` type in `RAGStructuredResponse.swift` followed this pattern but had no caller and was removed 2026-11-06; the live guided-generation types in that file are `RAGAnswer` and `DirectRAGAnswer`. `[evidence_level: code_verified, confidence: exact, evidence_source: grep -rn "ReasonedAnswer" OpenIntelligence (no hits), RAGStructuredResponse.swift:39 and :61]`)
- **2026-10-20, Context Window Limit, Private Cloud Compute (also corrected 2026-09-29).**   **Private Cloud Compute (`PrivateCloudComputeLanguageModel`, iOS/macOS 27+ only)**: Apple documents a **32K-token** context window, and the sample code in WWDC26 session 319 gives `contextSize` as 32768. The SDK reports the window only through an async `contextSize`; the `32768` in `FoundationModelTokenBudget.swift:50` is the app's synchronous fallback, not a value it measured. Queries are dynamically routed to PCC secure server enclaves for deep reasoning or when the context/chat history overflows the on-device 4K ceiling. (**Corrected 2026-10-20 against the working tree:** the app's planner decides after retrieval. Under Hybrid it picks PCC when the prompt and evidence as assembled, before anything is minimized, fit the window PCC reports and either the evidence overflows the device's reported window, which is 4,096 or more, or a Deep Think or Maximum answer draws on more than one document. "Deep reasoning" alone does not route there. `ModelExecutionPlanner.swift:77-103`, `RAGService+Generation.swift:1247-1259`, `[evidence_level: code_verified, confidence: exact]`)
- **2026-09-29, the opening block.** **Documentation status:** Apple-platform reference, last updated June 14, 2026, with its Private Cloud Compute availability and context-size lines corrected 2026-09-29. Its June 2026 repo notes are not a record of what the app does now: for routing read [`Docs/PRIVACY_AND_ROUTING.md`](../PRIVACY_AND_ROUTING.md), for limits [`HARD_LIMITS.md`](./HARD_LIMITS.md). The iOS/macOS 27 "Beta" labels below date from June; Apple's reference now lists 27.0 without a beta flag. Corrected 2026-09-29: this line called the file a historical reference not to be used as the source of truth for OpenIntelligence v4.1, which contradicted the June 14, 2026 update date below. `[evidence_level: documented, confidence: high, evidence_source: https://developer.apple.com/documentation/foundationmodels/privatecloudcomputelanguagemodel platform list (introducedAt 27.0, beta false), fetched 2026-09-29]`
- **2026-09-29, June 2026 Repo Grounding, the window sizes.** `RAGService.swift` delegates context size bounds based on the active model's routing window (4K for On-Device vs. 32K for PCC). Corrected 2026-09-29: those are Apple's documented figures, not constants in `RAGService.swift`, which sizes the plan's on-device and PCC budgets from the context sizes the SDK reports at runtime through `LiveFoundationModelCapabilityProvider`. Context assembly for a PCC-eligible question still sizes its evidence from the `32768` fallback in `FoundationModelTokenBudget.swift:50` (`RAGService+QueryPipeline.swift:511-513`). `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+Generation.swift:1236-1258, RAGService+QueryPipeline.swift:511-513; FoundationModelCapabilityProvider.swift:26,74; FoundationModelTokenBudget.swift:36-50]`
- **2026-09-29, Context Window Limit, on-device.**   **On-Device (`SystemLanguageModel.default`)**: Its window is what the SDK reports (`SystemLanguageModel.default.contextSize`), with **4,096 tokens** as the fallback (corrected 2026-09-29; `FoundationModelTokenBudget.swift:36-46`). Ideal for standard queries and fast offline processing.
- **2026-09-29, Context Window Limit, the note under the two models.** Corrected 2026-09-29: this section placed both paths under macOS 26+ and iOS 26+ and gave PCC a flat **32,768-token** window as fact. `PrivateCloudComputeLanguageModel` is `@available(iOS 27.0, macOS 27.0, visionOS 27.0, watchOS 27.0, *)`, and the 32,768 figure is Apple's documentation, not the app's measurement. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModels.swiftinterface:43-45,131-137 in the iPhoneOS SDK of Xcode 27.0 (27A266a); FoundationModelTokenBudget.swift:48-50]` `[evidence_level: documented, confidence: high, evidence_source: https://developer.apple.com/documentation/foundationmodels/adding-server-side-intelligence-with-private-cloud-compute and https://developer.apple.com/videos/play/wwdc2026/319/ (code at 5:58), both fetched 2026-09-29]` For the value the app receives on a device: `[evidence_level: unverified, confidence: low, evidence_source: HARD_LIMITS.md records the figure as not measured, and no device reading of PrivateCloudComputeLanguageModel.contextSize is recorded there]`
- **2026-08-27, Related docs.** Current State and Gaps *(that document no longer exists in this repository; noted 2026-08-27)*
