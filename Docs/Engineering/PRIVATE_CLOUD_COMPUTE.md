# Private Cloud Compute (PCC) Security Architecture Reference

This page is a short summary of how Apple describes Private Cloud Compute (PCC), and of what OpenIntelligence 5.9 does with it. The full routing rules, the consent step and the fallback are in [Privacy and Routing](../PRIVACY_AND_ROUTING.md), which wins where the two disagree.

> **Primary source**: [Apple Security: Private Cloud Compute](https://security.apple.com/blog/private-cloud-compute/)
> **Research source**: [Apple Security: PCC security research](https://security.apple.com/blog/pcc-security-research/)
> **Apple's part last checked**: April 24, 2026

PCC is Apple's service, on Apple's servers. OpenIntelligence doesn't run any of it and can't pick among Apple's server models: `PrivateCloudComputeLanguageModel` is the only server model class in the FoundationModels SDK, and the app has asked for it directly on iOS, iPadOS and macOS 27 since 5.2. Text about the app can say that PCC has a larger context window than the device, citing Apple, and [Hard Limits](./HARD_LIMITS.md) asks it not to name a size. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelSessionFactory.swift (the .privateCloudCompute case); FoundationModels.swiftinterface:45,98,260,295 in the iPhoneOS SDK of Xcode 27.0 (27A266a), whose only two LanguageModel conformances are PrivateCloudComputeLanguageModel and SystemLanguageModel]`

## What PCC Is

Private Cloud Compute is Apple's cloud inference system for Apple Intelligence requests that need more compute than the device has. Apple describes it as extending the device's privacy guarantees to the cloud, with Apple silicon servers, a hardened operating system, end-to-end encryption to validated PCC nodes, target diffusion, stateless processing and public transparency logs.

For OpenIntelligence, PCC is the one optional remote place an answer can be written, on iOS, iPadOS and macOS 27 and only after you agree. Reading files, indexing, searching and ranking stay on the device. `[evidence_level: artifact_derived, confidence: high, evidence_source: Docs/PRIVACY_AND_ROUTING.md; Docs/SHIPPED_CAPABILITIES.json:102]`

## Five Core Requirements

| # | Requirement | What It Means |
| --- | --- | --- |
| 1 | Stateless computation | User data is processed for the request and then deleted. |
| 2 | Enforceable guarantees | The privacy properties are enforced technically and don't rest on a policy. |
| 3 | No privileged runtime access | Apple SRE staff cannot use shells or debuggers to bypass privacy guarantees. |
| 4 | Non-targetability | Requests cannot be routed to a specific node for a targeted user attack without broader system compromise. |
| 5 | Verifiable transparency | Production PCC software images and measurements are made available for independent inspection. |

## Hardware and Software Stack

- Custom Apple Silicon server hardware.
- Secure Enclave and Secure Boot lineage.
- Hardened subset of iOS/macOS foundations for inference.
- No general-purpose remote shell or debugging path.
- Code signing and trust-cache enforcement.
- Sandbox isolation for inference processes.
- Public research tooling and transparency logs for PCC software releases.

## Data Flow

```text
User device
  -> validates PCC node software/certificates
  -> encrypts request to validated node public keys
  -> sends through relay/load-balancing infrastructure

PCC node
  -> decrypts inside trusted node boundary
  -> runs inference
  -> returns response
  -> deletes user data
```

## What This Means for OpenIntelligence

The app uses Apple's public Foundation Models framework. An answer goes to `SystemLanguageModel.default` on the device, or to `PrivateCloudComputeLanguageModel`. A plan made after retrieval picks which. Under Hybrid, which a new install starts on with the permission "Ask when needed", the plan picks PCC only when all of this is true:

- PCC is usable and the network is up.
- Someone can be asked or has already agreed: the app is in front, an action can bring it forward, or consent was given Just Once or is remembered.
- The prompt and evidence fit the window PCC reports. If PCC reports no window, Hybrid never picks it.
- The evidence doesn't fit the device's budget, or the mode is Deep Think or Maximum and the answer draws on more than one document. Standard never goes because a question is hard.

`[evidence_level: code_verified, confidence: exact, evidence_source: ModelExecutionPlanner.swift makePlan; RAGService+Generation.swift makePostRetrievalModelPlan; SettingsStore.swift (the default execution context and permission)]`

Finding and ranking passages always happens on the device. The final answer can be written on PCC. The reasoning sessions Deep Think and Maximum run before it stay on the device, unless PCC is chosen in the model picker, which lifts that pin (`budgetPin` in `RAGService+Agentic.swift`, since `6f29d2d`, 2026-07-30). Every call that goes passes the same consent check, `ensureCloudConsentIfNeeded` in `RAGService+StandardRetrieval.swift`. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+Agentic.swift:225-231; RAGService+StandardRetrieval.swift:880]`

Apple introduced `PrivateCloudComputeLanguageModel` in version 27.0 of its systems, so the app uses it only on 27 or later. On 26 the app reports PCC as unavailable, no plan targets it, and a request without a plan runs on the device. A PCC route that still reaches the session factory there throws `LLMError.modelUnavailable`, so a local answer is never labeled as PCC. Since 5.2 a release guard fails any build without its symbols. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelSessionFactory.swift (the .privateCloudCompute case); FoundationModelRoutePolicy.swift determineRoute; FoundationModelCapabilityProvider.swift]` `[evidence_level: documented, confidence: high, evidence_source: https://developer.apple.com/documentation/foundationmodels/privatecloudcomputelanguagemodel (introducedAt 27.0 on every listed platform), fetched 2026-09-29]` `[evidence_level: artifact_derived, confidence: high, evidence_source: Docs/SHIPPED_CAPABILITIES.json:108]`

If a planned PCC answer fails before any text has appeared, the app tries again on the device. When that works, a Standard answer's details show that PCC was intended and the device wrote it. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+Generation.swift]`

What the code assumes:

1. An on-device session is sized from the window the SDK reports (`SystemLanguageModel.default.contextSize`). While the model isn't available to the app it reads 0, and the app then uses the last size it read since launch, or 4,096 tokens if there wasn't one (`FoundationModelTokenBudget.contextSize`).
2. A plan sizes a PCC session from the window the SDK reports at run time (`PrivateCloudComputeLanguageModel.contextSize`, an async property). Apple documents that window as 32K tokens, and the sample code in WWDC26 session 319 gives it as 32768. The app also has its own `32768`, a fixed fallback. The planner doesn't use it, but the step that gathers evidence for a question that might go to PCC does (`computeContextCharBudget`), and [Hard Limits](./HARD_LIMITS.md) records it as not measured. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelCapabilityProvider.swift; ModelExecutionPlanner.swift; FoundationModelTokenBudget.swift contextSize]` `[evidence_level: documented, confidence: high, evidence_source: https://developer.apple.com/documentation/foundationmodels/adding-server-side-intelligence-with-private-cloud-compute (capability table, 4K against 32K) and https://developer.apple.com/videos/play/wwdc2026/319/ (code at 5:58), both fetched 2026-09-29]`
3. The servers are Apple's. The app reaches them only through Apple's system framework.
4. The Simulator isn't a device. PCC is reported as unavailable there, so anything about PCC has to be checked on a real iPhone, iPad or Mac.
5. Text about privacy should say what stays on the device (reading, indexing, searching, ranking), and that Apple's models write the answer.

## What Not To Say

- "OpenIntelligence operates its own Private Cloud Compute servers."
- "OpenIntelligence gets a 65K local context window."
- "PCC makes the app compliant with regulated workflow requirements."
- "The app can override Apple's cloud routing safety rules."

## What To Say

- "Apple's on-device model writes the answer. On iOS, iPadOS and macOS 27 you can let Apple's Private Cloud Compute write it instead, and the app asks you first unless you've set it to allow without asking." With PCC chosen in the model picker, Deep Think and Maximum can send their reasoning passes there too, so don't write that only the final answer can go. Don't give the two window sizes as the app's own figures. They're Apple's.
- "Your files are read, indexed and searched on your device, and stored there unless you put a library in iCloud."
- "Private Cloud Compute is Apple's service, and the app reaches it through Apple's own framework."

## Adapter Note

Apple documents adapters for Foundation Models. OpenIntelligence doesn't have one, so nothing should say it does until an adapter has been built, signed, distributed and measured in the app.

It would need:

- An adapter entitlement and a way to distribute it.
- Retraining for each version of Apple's model.
- Background Assets, or another way to deliver it.
- Measurements showing better answers with citations that are still right.

## References

- [Private Cloud Compute Blog Post](https://security.apple.com/blog/private-cloud-compute/)
- [Security research on Private Cloud Compute](https://security.apple.com/blog/pcc-security-research/)
- [Foundation Models Framework](https://developer.apple.com/documentation/FoundationModels)
- [Adding server-side intelligence with Private Cloud Compute](https://developer.apple.com/documentation/foundationmodels/adding-server-side-intelligence-with-private-cloud-compute) (added 2026-09-29)
- [TN3193: Managing the on-device foundation model's context window](https://developer.apple.com/documentation/technotes/tn3193-managing-the-on-device-foundation-model-s-context-window)
- [Apple Security Bounty](https://security.apple.com/bounty/)

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, What This Means for OpenIntelligence, assumption 1 (also corrected 2026-09-29).** 1. Local on-device sessions are budgeted from the window the SDK reports (`SystemLanguageModel.default.contextSize`), with 4,096 tokens as the fallback where that API is unavailable (`FoundationModelTokenBudget.swift:36-46`, corrected 2026-09-29).
- **2026-11-07, What This Means for OpenIntelligence, how the app reaches PCC (also corrected 2026-11-06).** [!IMPORTANT] OpenIntelligence runs Private Cloud Compute through `FoundationModels.PrivateCloudComputeLanguageModel`, which Apple introduced in iOS/macOS 27.0, and only on 27 or later. From 5.2 on, a release guard fails any build that lacks its symbols. Retrieval and ranking always stay on device. Final answer synthesis can go there. The intermediate Deep Think and Maximum reasoning sessions stay on device unless Private Cloud Compute is chosen in the model picker, which lifts their on-device pin (`RAGService+Agentic.swift:214` `budgetPin`, since `6f29d2d`, 2026-07-30; corrected 2026-11-06: this cited `AgenticOrchestrator+MultiChain.swift:936-950`, which holds no pin in `b914298b` or now. `[evidence_level: code_verified, confidence: exact, evidence_source: RAGService+Agentic.swift:214, AgenticOrchestrator+MultiChain.swift@b914298b:936-950]`); every call that goes passes the same consent check (`ensureCloudConsentIfNeeded`, `RAGService+StandardRetrieval.swift:873-1021`). On iOS/macOS 26 nothing is simulated: the capability snapshot reports PCC unavailable, so no plan targets it, a request with no plan runs on the device (Corrected 2026-11-07: this said the route policy also reported PCC unavailable; its own check went with `537b9bc4`, 2026-10-21), and a PCC route that reaches the session factory throws `LLMError.modelUnavailable` rather than running a local session under the PCC label. If a planned PCC answer fails before any text has streamed, the app retries it on device, and when that succeeds the execution receipt records PCC as intended and on-device as completed. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelSessionFactory.swift:86-110; FoundationModelRoutePolicy.swift:49-65; FoundationModelCapabilityProvider.swift:36-37,88-106; RAGService+Generation.swift:1641-1708]` `[evidence_level: documented, confidence: high, evidence_source: https://developer.apple.com/documentation/foundationmodels/privatecloudcomputelanguagemodel (introducedAt 27.0 on every listed platform), fetched 2026-09-29]` `[evidence_level: artifact_derived, confidence: high, evidence_source: Docs/SHIPPED_CAPABILITIES.json:108 (from 5.2 the release guard fails a build with zero PrivateCloudCompute symbols)]`
- **2026-10-20, What This Means for OpenIntelligence, the first paragraph and its note.** OpenIntelligence leverages Apple's public Foundation Models framework. The app supports dynamic route selection policies, routing standard/offline queries to `SystemLanguageModel.default` and reasoning-heavy or context-overflow queries to `PrivateCloudComputeLanguageModel`. > **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):** "reasoning-heavy" is looser than the rule. Under Hybrid, which a new install starts on with permission "Ask when needed", the post-retrieval planner picks PCC only when PCC is usable, the network is up, someone can be asked or has agreed (the app is in front, or from 5.7 an action can bring it forward, or consent is remembered or was given Just Once), the prompt and evidence as assembled, before anything is minimized, fit the window PCC reports, and either the evidence does not fit the device's budget or the mode is Deep Think or Maximum and the answer draws on more than one document. Standard never goes on difficulty alone, and when PCC reports no window Hybrid never picks it. `[evidence_level: code_verified, confidence: exact, evidence_source: OpenIntelligence/Services/RAG/Orchestration/ModelExecutionPlanner.swift:77-103, OpenIntelligence/Services/RAG/Orchestration/RAGService+Generation.swift:1215-1222 and :1247-1259 (makePostRetrievalModelPlan), OpenIntelligence/Services/Infrastructure/Configuration/SettingsStore.swift:50 and :454-461]`
- **2026-09-29, the opening block.** **Documentation status:** Corrected 2026-09-29. How OpenIntelligence routes to Private Cloud Compute, and every gate, consent and fallback rule on that route, is in [`Docs/PRIVACY_AND_ROUTING.md`](../PRIVACY_AND_ROUTING.md), which wins where this page disagrees. This page keeps Apple's own PCC summary and the claim boundaries. Until 2026-09-29 this block read "Verified for OpenIntelligence v4.3 on 2026-06-20" and named the codebase audit in `Docs/AUDIT/` as the source of truth; both predate PCC shipping in 5.2 on 2026-09-10. `[evidence_level: artifact_derived, confidence: high, evidence_source: Docs/SHIPPED_CAPABILITIES.json:100-108]`
- **2026-09-29, the paragraph under the title.** This document exists so OpenIntelligence does not overclaim PCC. PCC is Apple's cloud AI privacy architecture. OpenIntelligence does not own a PCC endpoint and cannot pick among Apple's server models: `PrivateCloudComputeLanguageModel` is the only server model class in the FoundationModels SDK, and since 5.2 the app requests it directly on iOS/macOS 27. Copy may say, citing Apple, that PCC has a larger context window than the device; [`HARD_LIMITS.md`](./HARD_LIMITS.md) asks it not to name a size. Corrected 2026-09-29: this paragraph said the app does not directly select Apple's server model and should not claim a larger context window through PCC at all, which 5.2 and Apple's PCC documentation have overtaken. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelSessionFactory.swift:86-102; FoundationModels.swiftinterface:45,98,260,295 in the iPhoneOS SDK of Xcode 27.0 (27A266a), whose only two LanguageModel conformances are PrivateCloudComputeLanguageModel and SystemLanguageModel]`
- **2026-09-29, What PCC Is, last paragraph.** PCC matters to OpenIntelligence as its one optional remote target: on iOS/macOS 27 the final answer may be generated there, after consent. The product should still be documented as local-first and Apple-native, because ingestion, indexing, retrieval and ranking stay on device. Corrected 2026-09-29: this sentence called PCC platform context only and ended "not as an app with direct access to Apple's server model", which 5.2 overtook. `[evidence_level: artifact_derived, confidence: high, evidence_source: Docs/PRIVACY_AND_ROUTING.md:7,116; Docs/SHIPPED_CAPABILITIES.json:102]`
- **2026-09-29, What This Means for OpenIntelligence, the note on iOS 26.** Corrected 2026-09-29. This block said that on iOS/macOS 26.x "PCC routes fall back cleanly to local simulation on `SystemLanguageModel.default` using a compatibility wrapper (`EngineSDKCompatibility.swift`)". That was true when it was written on 2026-06-27: the file then defined a local stand-in named `PrivateCloudComputeLanguageModel`, whose session initializers built the session on `SystemLanguageModel.default`. Commit `c6052df` removed the stand-in on 2026-07-15. The file now holds engine-SDK stubs and `EntitlementChecker`, and nothing that substitutes a model or a route. `[evidence_level: code_verified, confidence: exact, evidence_source: git show c6052df -- OpenIntelligence/Core/Support/EngineSDKCompatibility.swift; EngineSDKCompatibility.swift:1-159,162-235]`
- **2026-09-29, What This Means for OpenIntelligence, assumption 2.** 2. The execution plan budgets Private Cloud Compute (PCC) sessions from the context size the SDK reports at runtime (`PrivateCloudComputeLanguageModel.contextSize`, an async property). Apple documents that window as 32K tokens, and the sample code in WWDC26 session 319 gives it as 32768. The app's own `32768` is a hardcoded synchronous fallback: the execution planner does not use it, but context assembly for a PCC-eligible question sizes the evidence it prepares from it (`RAGService+QueryPipeline.swift:511-513`, `FoundationModelTokenBudget.swift:50`), and [`HARD_LIMITS.md`](./HARD_LIMITS.md) records it as not measured. On the automatic path PCC is chosen when the local budget does not fit, or when the evidence needs multi-document synthesis in Deep Think or Maximum, and only when the gates in `Docs/PRIVACY_AND_ROUTING.md` pass. Corrected 2026-09-29: this line gave "32,768 tokens" as the app's PCC budget. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelCapabilityProvider.swift:74; RAGService+Generation.swift:1236-1258; ModelExecutionPlanner.swift:77-89,132; FoundationModelTokenBudget.swift:48-50]` `[evidence_level: documented, confidence: high, evidence_source: https://developer.apple.com/documentation/foundationmodels/adding-server-side-intelligence-with-private-cloud-compute (capability table, 4K against 32K) and https://developer.apple.com/videos/play/wwdc2026/319/ (code at 5:58), both fetched 2026-09-29]`
- **2026-09-29, What To Say, the first line.** "OpenIntelligence routes the final answer between the on-device model and Apple's Private Cloud Compute, depending on the selected quality mode, the evidence and the context size; with Private Cloud Compute chosen in the model picker, Deep Think and Maximum can send their reasoning passes there too. PCC is used only on iOS and macOS 27, and only after you consent." Corrected 2026-09-29: this line gave the two windows as 4K and 32K. Those are Apple's documented figures, not ones the app measured, and `HARD_LIMITS.md` asks public copy not to name a PCC size; where a number is needed, attribute it to Apple.
