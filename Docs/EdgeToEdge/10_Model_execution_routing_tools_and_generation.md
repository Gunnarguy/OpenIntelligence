# Module 10. Model execution, routing, tools, and generation

Sixty-two concepts. Choosing which model answers, building the session, and generating: the plan, the route, the session, the stream, the receipt.

## The ladder

**Like you're five.** After the cards are on the desk, the librarian decides who writes. Usually the writer sitting right there. Sometimes nobody, because there isn't enough. And sometimes the pile is too big for the small desk, so she asks if she can carry it to Apple's special room, and tells you how many cards she'd carry and why; if you once told her to always go ahead, she stops asking.

**Like an idiot.** Only after retrieval does the app decide where to generate. Four outcomes: abstain (not enough evidence), deterministic (meant for a rule that extracts the answer, and nothing chooses it today), on-device (Apple's built-in model, the normal case), or Private Cloud Compute (Apple's cloud, built so Apple can't read it either). The cloud is picked if you chose it in the model picker, the evidence doesn't fit locally, or the answer is a Deep Think or Maximum one drawn from more than one document, and only if the evidence fits the cloud's window, the network is up and you've consented on a sheet that shows how much would be sent and why. Every cloud plan has an on-device fallback. The model streams a typed answer: a list of claims, each with the IDs of the chunks that support it.

**Like less of an idiot.** The plan is an immutable object with a target, a reason, token estimates, a fallback and a policy version. The route policy maps it to a Foundation Models session. The session factory builds the session with instructions, optional tools and an optional saved transcript. Generation uses constrained decoding into `@Generable` types, so the output is a `RAGAnswer` with reasoning, answer, confidence, citations, atomic claims and matched terms, not free text to be parsed. A receipt records what was intended, what was attempted and what completed, so the badge on screen reflects the route that actually ran, not the one you picked in settings.

**Average Joe.** Why route after retrieval? Because before retrieval the app doesn't know how big the evidence is or what exact text would leave the phone, so it can't ask for meaningful consent. Can you pick the advanced on-device model? No. Apple's system decides which model a device runs, and the app uses the one it's given. Since 5.8 Settings shows the name the system reports for it, AFM 3 Core or AFM 3 Core Advanced. The old setting's name still works and runs that same model. Does the cloud get a bigger context window? Yes: 32,768 tokens, against 8,192 on a Mac or a current iPhone.

**Dot-connector.** Two vocabularies to keep apart. Execution context (automatic, on-device only, prefer cloud, cloud only) is the user's privacy policy. Quality mode is effort. They're independent: Maximum with on-device-only never leaves the phone. Also: the whole cloud apparatus (consent, transmission record, minimized payload, quota state, reasoning level) is labeled Dormant in the word bank because, when the bank was written on 2026-08-27, shipped App Store builds had carried zero PCC symbols; 5.2 (build 451, 2026-09-10) shipped them, for use on iOS 27 and macOS 27, so the label is out of date. The code compiles under Swift 6.4 and iOS 27 but a given build is a build fact, not a source fact. On iOS 26 the route is always on-device. `[evidence_level: artifact_derived+code_verified, confidence: high, evidence_source: Docs/SHIPPED_CAPABILITIES.json private_cloud_compute (shipping since 2026-09-10, build 451); ci_scripts/ci_post_xcodebuild.sh:93, 107-118; FoundationModelCapabilityProvider.swift:36-81; corrected 2026-09-29 from "shipped App Store builds have carried zero PCC symbols"]`

**Expert.** `ModelExecutionPlanner.makePlan`: abstain when evidence is insufficient; deterministic when an extractor answers; PCC when it can be used, the network is up, the app is in front or consent is granted, the prompt and evidence fit the window the cloud reports, and either Private Cloud Compute was picked (that case skips the window test), the local budget does not fit or the answer is a Deep Think or Maximum one from more than one document, reason local context exceeded or complex synthesis; otherwise on-device with reason network unavailable, consent unavailable or local context fits. Fallback on-device for every cloud plan; stages retrieve (deterministic), synthesise (target), verify (deterministic). Cloud evidence minimiser: chunks in rank order, per-chunk allowance `min(remaining, max(240, maxChars / min(count, 8)))`, prefix-cut. `FoundationModelRoutePolicy`: with a plan, deterministic/on-device/abstain map to on-device and cloud maps to cloud with reasoning none/moderate/deep by mode; a request with no plan always routes on-device. The Swift 6.4, iOS/macOS 27, entitlement, availability and quota checks live in `FoundationModelCapabilityProvider.swift` and feed the planner's `capability.canUsePCC`. `FoundationModelSessionFactory`: on-device `SystemLanguageModel.default`, availability guard, session from saved transcript with prewarm when a transcript exists and tools are enabled, else compiled instructions; the advanced route executes the default model and corrects the reported route; cloud creates the PCC model with entitlement and quota guards. `GenerationOptions`: Standard's temperature is at most 0.4, and 0.2 or lower with weak evidence or a High Precision library. A Deep Think or Maximum call uses its step's own value, the adaptive profile's, or 0.5. `maximumResponseTokens` comes from settings when positive. `streamResponse` with a continuation-prompt path for partial completions and response-tail trimming after termination. `FoundationModelToolRegistry.createTools` registers six tools: RetrieveCorpusEvidence, InspectDocument, CompareTopicAcrossDocuments, GetLibraryOverview, CountPattern, SearchExactPattern. No answer in any mode is given them. A cloud request that fails pauses nothing: 5.9's code had a pause for it that nothing called, and it was removed for 5.9.1. `ModelExecutionReceipt` records intended, actual and completed targets, attempts, quota, fallback reason, policy version and timing. Consent choices: allow once, allow and remember, deny. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelToolRegistry.swift:329-391 (six appends; six Tool structs at :45-245, the six never registered deleted in 5.7, commit 67977e40), FoundationModelSessionFactory.swift:32 (its only caller); corrected 2026-09-29 from "registers ten tools"]`

**Expert's expert.** Corrections to the bank. The tool registry defines and registers six tools, so "approximately six" was right. `CloudTransmissionRecord` and the consent prompt are real, compiled code with a preview; "Dormant" described shipped reach, not compilation, and shipped reach arrived with 5.2 on 2026-09-10. The on-device model's placement across CPU, GPU and Neural Engine is Apple's decision and unobservable from the app, so any sentence that says where the language model runs is speculation. And no plan reaches the deterministic target, because the only code that builds the planner's evidence passes `requiresExactExtraction: false`, and one that did would still run the on-device model. Two paths do answer without writing: Deep Think and Maximum's precision shortcut, which returns a value the extractor locked before any session, and Standard's fallback after a failed or empty generation, which returns an extracted value or excerpts. In Standard a locked value can also replace the model's answer, only when that answer doesn't already state it.

## Every concept

### @Generable (Core, verified) and @Guide (Core, verified) and Constrained decoding (Core, verified) and Structured generation (Core, verified)
- **Idiot:** the model has to fill in a form, not write an essay.
- **Dot-connector:** typed fields with natural-language guides; decoding restricted to the schema; claims, citations, confidence and refusal become machine-readable without fragile JSON parsing.
- **Expert:** `RAGStructuredResponse` types; `FoundationModelStructuredGenerator`; converted into `StructuredAnswer` before verification.

### Abstain execution target (Core, verified)
- **Idiot:** the plan can be "don't answer."
- **Dot-connector:** no model should turn absent or contradictory evidence into fluent certainty.
- **Expert:** `ModelExecutionPlan` target selected when evidence or authorization fails before execution.

### Active model (Core, verified) and Selected model (Core, verified) and ModelResolutionService (Support, verified)
- **Idiot:** what you asked for versus what actually ran, and the thing that keeps them straight.
- **Dot-connector:** fallback, availability and route policy make them differ; a picker label is not proof.
- **Expert:** `LLMModelType` for selection; resolution state observes settings and `RAGService` and updates the UI.

### AdapterManager (Historical, removed in 5.7)
- **Idiot:** an adapter that would have picked a model backend.
- **Dot-connector:** nothing referenced it, so it was removed.
- **Expert:** `RAGService` holds its `LLMService` directly.

### advanced20B preference alias (Historical, verified) and core3B preference alias (Historical, verified)
- **Idiot:** old menu names that both mean "on device."
- **Dot-connector:** stored preferences keep resolving without claiming a choice Apple doesn't give.
- **Expert:** canonicalised in `FoundationModelRoutePolicy`; the advanced route executes the default model and reports on-device.

### Apple Foundation Models (Core, verified) and SystemLanguageModel.default (Core, verified) and LanguageModelSession (Core, verified)
- **Idiot:** Apple's built-in writer, and one conversation with it.
- **Dot-connector:** the OS owns availability, updates and hardware scheduling; the app queries capability rather than assuming a parameter count; a session carries instructions, tools, transcript and calls.
- **Expert:** created after route and budget resolution by the session factory; the app cannot place the model on a processor.

### Atomic claim (Core, verified)
- **Idiot:** one fact per sentence.
- **Dot-connector:** verifiable separately; the unit Gate B grades.
- **Expert:** in `RAGAnswer` and `StructuredAnswer`.

### Citation namespace (Core, verified) and Evidence source label (Core, verified)
- **Idiot:** S1 in the text is chip 1 below it, always.
- **Dot-connector:** a cited answer is unsafe if labels can drift between prompt, output, chips and source views.
- **Expert:** assigned by the prompt compiler; validated when the structured response is built; the agentic chain once resolved against the wrong array.

### Cloud consent (Conditional, verified in code; Dormant in reach until 5.2) and Cloud transmission record (Conditional, verified; Dormant in reach until 5.2) and Minimized cloud payload (Conditional, verified; Dormant in reach until 5.2) and PCC quota state (Conditional; Dormant until 5.2) and PCC reasoning level (Conditional; Dormant until 5.2) and Private Cloud Compute target (Conditional; Dormant until 5.2)
- **Idiot:** the whole "outside room" apparatus: ask, record what left, send the minimum, check the meter, pick how hard the cloud thinks.
- **Dot-connector:** consent after the exact payload is known; an audit record of provider, model, preview, counts, hashes, bytes, plan and reason; only selected evidence, never the library; quota available/limit reached/unsupported/unknown; reasoning none/moderate/deep by mode. All real, all compiled, none reachable in a build without PCC symbols; App Store builds have carried them since 5.2 (build 451, 2026-09-10), and the release guard fails a 5.2-or-later build that has none. `[evidence_level: artifact_derived+code_verified, confidence: high, evidence_source: Docs/SHIPPED_CAPABILITIES.json private_cloud_compute; ci_scripts/ci_post_xcodebuild.sh:93, 107-118; CloudConsentPromptView.swift:7, 57-59, 172-196, where the sheet's details, collapsed until Show Details, list provider, model, prompt and context character counts, chunk count, payload size and route reason, not the text; CloudConsentPromptView.swift:206-213 with RAGService+Consent.swift:173-175 and RAGService+StandardRetrieval.swift:1026-1030, where Always Allow stores the consent and the sheet stops appearing; corrected 2026-09-29 from Dormant labels, and in the ladder's first two rungs from a sheet that showed the exact payload and always asked]`
- **Expert:** `CloudTransmission.swift`, `CloudConsentPromptView`, the minimiser in the planner, `FoundationModelRoute`, `ModelExecutionReceipt`; gated by `pccAvailable` in `FoundationModelCapabilityProvider.swift`.

### Deterministic execution target (Dormant, verified)
- **Idiot:** meant for a rule that copies the answer out. Nothing chooses it today.
- **Dot-connector:** when structure already yields the answer, generation adds risk and latency.
- **Expert:** no plan is deterministic, because the only code that builds the planner's evidence passes `requiresExactExtraction: false` (`RAGService+Generation.swift:1241`), and `RAGService` would run one like `.onDevice`. The answers with no writing are Deep Think and Maximum's precision shortcut and Standard's fallback after a failed generation.

### DirectRAGAnswer (Conditional, verified) and RAGAnswer (Core, verified) and Reasoning-first field order (Conditional, verified)
- **Idiot:** the form the writer fills in, with a "show your reasoning" box first.
- **Dot-connector:** the smaller form skips reasoning for direct answers; the reasoning field first encourages finding facts before committing.
- **Expert:** `RAGStructuredResponse`.

### Execution attempt (Core, verified), Execution fallback (Core, verified), ModelExecutionReceipt (Core, verified), Route reason (Core, verified), Policy version (Support, verified)
- **Idiot:** the receipt: what was tried, in order, what worked, and why.
- **Dot-connector:** the badge and the debugging both come from the receipt, not from settings; fallback must be explicit.
- **Expert:** attempts appended as calls occur; `policyVersion` on plan and receipt.

### Execution context (Core, verified)
- **Idiot:** your privacy setting.
- **Dot-connector:** automatic, on-device only, prefer cloud, cloud only; independent of quality mode.
- **Expert:** `LLMModel.swift` enum; resolved before planning, enforced again at plan creation.

### Fail-closed routing (Core, verified)
- **Idiot:** if unsure, stay home.
- **Dot-connector:** denied, unknown, unsupported, unavailable or exhausted never becomes a cloud attempt.
- **Expert:** enforced in planning, consent, quota checks and receipt invariants; `RouteEvalMetrics`.

### Foundation Model preference (Core, verified) and InferenceConfig (Core, verified)
- **Idiot:** your model choice, and the bundle of settings every call uses.
- **Dot-connector:** one consistent expression of user and policy intent for all calls in a query, including agentic synthesis.
- **Expert:** preference in `InferenceConfig`; interpreted before session construction.

### Foundation Model tool (Conditional, verified), FoundationModelToolRegistry (Conditional, verified), Registered retrieval tools (Conditional, verified, six), Tool call (Conditional, verified), Tool-call counter (Support, verified)
- **Idiot:** things the writer is allowed to ask the librarian to do, and a counter so it can't ask forever.
- **Dot-connector:** typed, allowlisted operations keep the model inside local data; schema costs tokens; a query-scoped counter bounds loops.
- **Expert:** six `Tool` structs, registered by `createTools`; `ToolCallCounter`. No answer written from passages gets one: Standard turns them off once evidence is assembled, its answer in an empty library turns them off too, and every Deep Think and Maximum call passes `disableTools: true`. They stay attached in one case, Standard's direct chat after a search that found nothing (`RAGService+Generation.swift:415`, `RAGService+QueryExits.swift:52`).

### FoundationModelSessionFactory (Core, verified) and Session use case (Core, verified) and Session transcript (Core, verified) and Transcript persistence (Support, verified)
- **Idiot:** the one place sessions are built, labeled by job, with memory that can be saved.
- **Dot-connector:** central construction keeps instructions, tools and routing consistent; different jobs get different instructions; the transcript grows and is reset when the budget requires.
- **Expert:** `FoundationModelTranscriptStore`, `TranscriptPersistenceService`; resume with prewarm when a transcript exists and tools are enabled.

### LLMService (Core, verified) and Local OpenAI-compatible server backend (Dormant, verified)
- **Idiot:** the department that talks to the model; and a connection to a local server that isn't in the build.
- **Dot-connector:** retrieval shouldn't know session details; UI shouldn't own model state.
- **Expert:** `LLMService` (556 lines) and Apple's model behind it in `AppleFoundationLLMService.swift` (2,128 lines), both counted at 5.9. `LocalOpenAIServerLLMService` is wrapped in `#if false`, so it is not in the build.

### Matched terms (Support, verified)
- **Idiot:** the words the writer says it found.
- **Dot-connector:** a diagnostic. It says nothing about whether the answer is right.
- **Expert:** field on `RAGAnswer`.

### Maximum generation tokens (Core, verified), Temperature (Core, verified), Top-p (Support, verified)
- **Idiot:** how long, how random, how narrow.
- **Dot-connector:** output cap bounds latency; low temperature suits exact values; nucleus sampling applies where the backend supports it.
- **Expert:** `maxTokens` default 512 into `maximumResponseTokens`; temperature at most 0.4 in Standard, and the step's own, the profile's or 0.5 in Deep Think and Maximum; `samplingMode .topP`.

### Model availability state (Core, verified)
- **Idiot:** is the writer even here today?
- **Dot-connector:** available, simulator unsupported, unsupported device, Apple Intelligence off, model preparing; fail explicitly, early.
- **Expert:** checked at SDK and query entry in `OpenIntelligenceEngine`.

### ModelExecutionPlan (Core, verified) and Post-retrieval routing (Core, verified)
- **Idiot:** the decision, made after the cards are on the desk.
- **Dot-connector:** a checkable decision based on the exact minimized evidence, not a vague preference.
- **Expert:** immutable; target, reason, estimates, fallback, policy version; created after packing, before consent and execution.

### On-device execution target (Core, verified)
- **Idiot:** the normal case.
- **Dot-connector:** was the only generative target in shipping App Store builds until 5.2 added Private Cloud Compute on iOS and macOS 27. `[evidence_level: artifact_derived+code_verified, confidence: high, evidence_source: Docs/SHIPPED_CAPABILITIES.json private_cloud_compute; FoundationModelSessionFactory.swift:87-88; FoundationModelCapabilityProvider.swift:36-37; corrected 2026-09-29 from "the only generative target in shipping App Store builds"]`
- **Expert:** `SystemLanguageModel.default` through the session factory.

### Partial stream completion (Core, verified) and Response-tail trimming (Core, tests verified) and Streaming generation (Core, verified) and Time to first token (Support, verified) and Tokens per second (Support, verified)
- **Idiot:** the answer arrives word by word; if it cuts off, keep what's good and tidy the edge; and the stopwatch numbers.
- **Dot-connector:** partial text beats nothing when marked incomplete; since 5.8 an answer that stops early is continued up to three times; trimming removes broken trailing structure; TTFT separates setup from streaming; TPS measures throughput, not quality.
- **Expert:** `RAGService+Streaming`; `ResponseTailTrimmingTests`; recorded in diagnostics.

### PCC suppression cooldown (Historical, verified)
- **Idiot:** meant to stop the app knocking after the cloud fails.
- **Dot-connector:** it never happens. A cloud request that fails pauses nothing, and that answer falls back to the device.
- **Expert:** in 5.9 `suppressPCC(for:reason:)` set `pccSuppressedUntil`, the coordinator and the orchestrator checked it, and nothing called it. All of it was removed for 5.9.1. `[evidence_level: code_verified, confidence: exact, evidence_source: a search of the 5.9.1 source for both names finds none, 2026-12-25]`

### Prompt compiler (Core, verified)
- **Idiot:** writes the instructions the model reads.
- **Dot-connector:** intent, excerpts, labels, grounding rules, format and route constraints; must stay in sync with citation and verification expectations.
- **Expert:** `FoundationModelPromptCompiler` after packing, before the session request.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the ladder, first rung.** Sometimes a rule can just copy the answer out. And sometimes the pile is too big **Corrected 2026-12-24:** no plan picks the rule.
- **2026-12-24, the ladder, second rung.** deterministic (a rule extracts the answer directly), on-device
- **2026-12-24, the ladder, second rung, the cloud.** The cloud is picked only if the evidence doesn't fit locally or the question is genuinely hard, and only if
- **2026-12-24, the ladder, Average Joe.** Why does "advanced on-device model" exist as an option if there's no such model? Because older settings stored it; the alias now runs the default model and corrects its own telemetry rather than claiming a tier that never ran. Why does the cloud not get a bigger context window? Because Apple's per-session limit is 4,096 tokens for both; the cloud buys a bigger model, not a bigger desk. **Corrected 2026-12-24:** (`SettingsView+List.swift:528-535`, `FoundationModelTokenBudget.swift:55, 82-96`)
- **2026-12-24, the ladder, Expert, the cloud condition.** when `capability.canUsePCC && constraints.networkAvailable && (constraints.isForegroundInteractive || constraints.consentGranted) && (!localBudget.fits || complexity.requestsPCC)`, reason local context exceeded or complex synthesis;
- **2026-12-24, the ladder, Expert, no plan.** without a plan, `core3B` and `advanced20B` aliases force on-device, manual cloud forces cloud, automatic reads the on-device limit from the system model and routes cloud only when the estimate exceeds it and `isPCCAvailable` (Swift 6.4, iOS/macOS 27, entitlement, cloud model available, quota not reached). (Corrected 2026-11-07: from 5.7, commit 537b9bc4, a request with no plan always routes on-device and `isPCCAvailable` is gone; the Swift 6.4, iOS/macOS 27, entitlement, availability and quota checks live in `FoundationModelCapabilityProvider.swift:36-81` and feed the planner's `capability.canUsePCC`; `FoundationModelRoutePolicy.swift:48-66`.)
- **2026-12-24, the ladder, Expert, temperatures.** `GenerationOptions`: temperature 0.4/0.4/0.3, `maximumResponseTokens` from settings when positive (default 512). **Corrected 2026-12-24:** (`RAGService+Agentic.swift:396`)
- **2026-12-24, the ladder, Expert, tools.** ; six more are defined in the same file and never registered: SearchDocuments, ListDocuments, GetDocumentSummary, GetCorpusStats, FindRelatedDocuments, CompareDocuments. (Corrected 2026-11-07: those six were deleted in 5.7, commit 67977e40; the file now defines only the six it registers.) **Corrected 2026-12-24:** Standard's direct chat in an empty library kept them until its configuration turned tools off too (`RAGService+QueryExits.swift:794-799`).
- **2026-12-24, the ladder, Expert, suppression.** PCC suppression: `suppressPCC(for:reason:)` sets `pccSuppressedUntil` after a route failure and the coordinator checks it before planning.
- **2026-12-24, the ladder, Expert's expert, tools.** The tool registry registers six tools and defines twelve, so "approximately six" was right; this module said ten until 2026-09-29. (Corrected 2026-11-07: since 5.7, commit 67977e40, it defines six.)
- **2026-12-24, the ladder, Expert's expert, the deterministic target.** And the deterministic target is where a surprising share of lookup answers come from: when structured table lookup or pattern extraction succeeds with confidence, the language model is never called, which is both the fastest path and the one with zero hallucination risk.
- **2026-12-24, the note after the ladder.** **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):** five statements in the ladder above need the code's terms. The cloud rung has two more conditions: the prompt and evidence as assembled, before anything is minimized, must fit the window PCC reports, and "the question is genuinely hard" means exactly one thing, a Deep Think or Maximum answer drawn from more than one document. Standard never goes on difficulty alone. A new install is on Hybrid with permission "Ask when needed", so this rule is live from the first question. The cloud does get a bigger window: the app sizes PCC at 32,768 tokens (the figure Apple documents, and the app's fallback), against the device's own, 4,096 on the owner's iPhone and 8,192 on his Mac. No plan reaches the deterministic target today, because the only code that builds the planner's evidence passes `requiresExactExtraction: false`, and one that did would not skip the model: `RAGService` runs `.deterministic` exactly like `.onDevice`, and the route policy maps it to on-device, so Standard would still generate. What replaces the model's answer is the extracted-value override after generation, and from 5.7 only when the model's answer does not already state the value. The paths that answer without the model are Deep Think and Maximum's precision shortcut, which returns a locked value before the orchestrator runs, and Standard's reliability fallback after a failed or empty generation, which returns an extracted value or, when its own on-device retry fails too, excerpts alone. The typed `@Generable` answer is used only when the estimated request fits 3,600 tokens, and otherwise the answer streams as plain text. The temperatures 0.4, 0.4 and 0.3 are read only on Standard's path. Tools: six are registered, Standard withdraws them once evidence is assembled, and no Deep Think or Maximum call is given them. Standard's direct chat in a library with no documents is the one call that keeps them. `[evidence_level: code_verified, confidence: exact, evidence_source: OpenIntelligence/Services/RAG/Orchestration/ModelExecutionPlanner.swift:24-130, OpenIntelligence/Services/Infrastructure/Configuration/SettingsStore.swift:50 and :454-461, OpenIntelligence/Services/AIPlatform/AppleFoundationModels/FoundationModelTokenBudget.swift:25-40, OpenIntelligence/Services/RAG/Orchestration/RAGService+QueryRetrieval.swift:206, RAGService+Generation.swift:1185-1186, RAGService+Generation.swift:1247-1259, RAGService+QueryPipeline.swift:930 and RAGService+QueryAnswer.swift:207-236, RAGService+AgenticQuery.swift:124-300, RAGService+Generation.swift:86-387 (the reliability fallback), :1504, RAGService+QueryPipeline.swift:238, RAGService+QueryContext.swift:1131-1136, RAGService+QueryExits.swift:796-801 (the direct chat), OpenIntelligence/Services/AIPlatform/AppleFoundationModels/FoundationModelRoutePolicy.swift:35-37, OpenIntelligence/Services/Agentic/AgenticOrchestrator+ReasoningChain.swift:623]`
- **2026-12-24, AdapterManager.** ### AdapterManager (Support, verified; removed in 5.7 on 2026-10-20: nothing referenced it) - **Idiot:** the adapter that picks a model backend. - **Dot-connector:** decouples the engine from one implementation; carries legacy transitions. - **Expert:** resolves an `LLMService` before execution.
- **2026-12-24, the preference aliases, Dot-connector.** without claiming a model Apple doesn't expose. **Corrected 2026-12-24:** the system names the advanced model since iOS 27, and an app still can't choose it.
- **2026-12-24, Cloud consent, Expert.** gated by `isPCCAvailable` (removed in 5.7, commit 537b9bc4; the guard is now `FoundationModelCapabilityProvider`'s `pccAvailable`, `FoundationModelCapabilityProvider.swift:36-81`).
- **2026-12-24, Deterministic execution target, heading and first rung.** ### Deterministic execution target (Core, verified) - **Idiot:** a rule copies the answer out; no writer needed.
- **2026-12-24, Deterministic execution target, Expert.** - **Expert:** selected after high-confidence extraction; skips the model call. **Corrected 2026-10-20:** no plan is deterministic today, because the only code that builds the planner's evidence passes `requiresExactExtraction: false`, and one would not skip the model: `RAGService` handles `.deterministic` with `.onDevice`, so Standard would generate on the device, and the extracted value can then replace the answer after generation. The answers with no model call are Deep Think and Maximum's precision shortcut and Standard's reliability fallback, an extracted value or excerpts alone (`RAGService+QueryRetrieval.swift:206`, `RAGService+Generation.swift:1185-1186`, `RAGService+QueryPipeline.swift:930` and `RAGService+QueryAnswer.swift:207-236`, `RAGService+AgenticQuery.swift:124-300`, `RAGService+Generation.swift:86-387`).
- **2026-12-24, Foundation Model tool, Expert.** - **Expert:** twelve `Tool` structs in the registry file, six registered by `createTools`; attached only when the plan allows; `ToolCallCounter`. **Corrected 2026-10-20:** Standard turns them off once evidence is assembled, and every Deep Think and Maximum session and synthesis passes `disableTools: true`, so no answer path in Deep Think or Maximum gets a tool (`RAGService+QueryContext.swift:1131-1136`, `AgenticOrchestrator+ReasoningChain.swift:623`, `:1267`, `AgenticOrchestrator+Maximum.swift:924`).
- **2026-12-24, LLMService, heading and two rungs.** ### LLMService (Core, verified) and Local OpenAI-compatible server backend (Conditional, verified) - **Idiot:** the department that talks to the model; and a developer switch to talk to a local server instead. - **Dot-connector:** retrieval shouldn't know session details; UI shouldn't own model state; the local server adapter gets the same packed prompt.
- **2026-12-24, LLMService, Expert.** - **Expert:** `LLMService` (423 lines since the 2026-11-05 split moved the Apple Foundation Models class to `AppleFoundationLLMService.swift`, 1,925 lines); `LocalOpenAIServerLLMService`. **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):** the local server backend is wrapped in `#if false`, so it is not in the build. Read it as Dormant, not Conditional. `[evidence_level: code_verified, confidence: exact, evidence_source: OpenIntelligence/Services/LLM/LocalOpenAIServerLLMService.swift:14 and :326]`
- **2026-12-24, Matched terms, Dot-connector.** - **Dot-connector:** a diagnostic, not a truth signal. **Corrected 2026-12-24:** the wording only.
- **2026-12-24, Temperature, Expert.** 0.4/0.4/0.3; `samplingMode .topP`.
- **2026-12-24, Partial stream completion, Dot-connector.** trimming removes broken trailing structure; **Corrected 2026-12-24:** (`Docs/USER_CHANGELOG.md`, 5.8)
- **2026-12-24, PCC suppression, heading.** ### PCC suppression cooldown (Support, verified)
- **2026-12-24, PCC suppression, all rungs.** - **Corrected 2026-12-24:** this pause never happens. `suppressPCC` is written and checked for, and nothing calls it, so a cloud request that fails pauses nothing. `[evidence_level: code_verified, confidence: high]` - **Idiot:** after the cloud fails, don't keep knocking. - **Dot-connector:** repeated attempts at an unavailable route waste latency and can loop. - **Expert:** `suppressPCC(for:reason:)` sets `pccSuppressedUntil`; checked by the coordinator and the orchestrator before planning.
- **2026-12-24, when the cloud is picked.** The cloud is picked only if the evidence doesn't fit locally, or the answer is a Deep Think or Maximum one drawn from more than one document, and only if
