# Apple Intelligence Foundation Language Models: Tech Report 2025

A summary of Apple's 2025 report on its foundation models, and what it meant for OpenIntelligence. The figures are Apple's and describe the models and the framework of version 26. Version 27 added `PrivateCloudComputeLanguageModel`, which the app has used since 5.2, and new on-device models, so for what 5.9 does read [Privacy and Routing](../PRIVACY_AND_ROUTING.md).

> **Source**: [arXiv:2507.13575v3](https://arxiv.org/abs/2507.13575) (August 2025)
> **Apple Research**: [machinelearning.apple.com/research/apple-foundation-models-tech-report-2025](https://machinelearning.apple.com/research/apple-foundation-models-tech-report-2025)
> **Checked against the report**: April 24, 2026

## What OpenIntelligence 5.9 uses

The report covers more than an app can use. This is the app's part of it:

- Answers come from Apple's Foundation Models framework, where the device has it.
- On-device work is sized from the window the SDK reports, or 4,096 tokens if it has never reported one (`FoundationModelTokenBudget.contextSize`).
- Private Cloud Compute (PCC) is an optional route on iOS, iPadOS and macOS 27, since 5.2 (2026-09-10). The final answer can go there after you agree. With PCC chosen in the model picker, Deep Think and Maximum can send their reasoning passes there too, behind the same consent check. On version 26 the app stays on the device. Whether the model behind that API is this report's PT-MoE server model isn't established here. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelSessionFactory.swift; RAGService+Agentic.swift:225-231]` `[evidence_level: artifact_derived, confidence: high, evidence_source: Docs/SHIPPED_CAPABILITIES.json:100-108; Docs/Archive/CHANGELOG_2.0_to_5.2.md:12-25]`
- Foundation Models writes the answers and the guided output. It can call tools, though Standard drops them once it has gathered its passages, and Deep Think and Maximum pass none. Vectors come from a Core ML model, IBM's `granite-embedding-small-english-r2` (`EmbeddingService.swift`).
- The app finds passages first and sends the model only those. It doesn't rely on a long context window.

See also:

- [Apple Intelligence and Foundation Models Research](../Research/APPLE_INTELLIGENCE_AND_FOUNDATION_MODELS.md)
- [Private Cloud Compute](./PRIVATE_CLOUD_COMPUTE.md)
- [Hard Limits](./HARD_LIMITS.md)

---

## Table of Contents

1. [Two Models, Not One](#two-models-not-one)
2. [On-Device Model (~3B)](#on-device-model-3b)
3. [Server Model (PT-MoE)](#server-model-pt-moe)
4. [Vision Encoders](#vision-encoders)
5. [Context Windows](#context-windows)
6. [Compression & Quantization](#compression--quantization-summary)
7. [Foundation Models Framework](#foundation-models-framework)
8. [Training Data](#training-data)
9. [Benchmark Performance](#benchmark-performance)
10. [What the Model IS and IS NOT](#what-the-model-is-and-is-not)

---

## Two Models, Not One

Apple Intelligence runs **two separate foundation models**:

| Property        | On-Device                               | Server (PCC)                               |
| --------------- | --------------------------------------- | ------------------------------------------ |
| Parameters      | ~3B                                     | Undisclosed (large MoE)                    |
| Architecture    | Dense transformer with KV-cache sharing | PT-MoE (Parallel-Track Mixture-of-Experts) |
| Compression     | 2-bit QAT                               | 3.56-bit ASTC                              |
| KV cache        | 8-bit quantized                         | 8-bit quantized                            |
| Embedding table | 4-bit (QAT joint training)              | 4-bit (post-training)                      |
| Runs on         | Apple Silicon (iPhone, iPad, Mac)       | Private Cloud Compute                      |
| Context window  | **4096 tokens** (TN3193)                | Trained on up to **65K tokens**            |
| Vision backbone | ViTDet-L (300M params)                  | ViT-g (1B params)                          |
| Tokenizer vocab | 150K tokens                             | 150K tokens                                |
| Languages       | 16                                      | 16                                         |

On version 26 the Foundation Models framework gives other developers only the on-device ~3B model, and the server model works for Apple's own features. Version 27 added `PrivateCloudComputeLanguageModel`, Apple's server-side model class for apps.

---

## On-Device Model (~3B)

### Architecture: KV-Cache Sharing

The on-device model is split into **two blocks** at a 5:3 depth ratio:

- **Block 1** (62.5% of layers): Standard transformer, generates KV caches
- **Block 2** (37.5% of layers): **No key/value projections**. It shares the KV cache from Block 1

This means:

- KV cache memory reduced by **37.5%**
- Block 2 is bypassed during prefill → TTFT (time-to-first-token) reduced by **~37.5%**

### Training Pipeline

1. Trained dense ~3B model for ~14T tokens
2. Sparse-upcycled a **64-expert MoE teacher** from a pre-trained ~3B model using 1T high-quality data
3. Retrained the dense model for the last **10% of tokens (~1.4T)** using distillation loss from the MoE teacher
4. Teacher training cost reduced by **90%**

### Compression to 2-bit

- **Quantization-Aware Training (QAT)**, which happens during training and not after it
- Learnable clipping factor `f` per weight tensor
- Balanced 2-bit set: `{-1.5, -0.5, 0.5, 1.5}` (smoother than `{-2, -1, 0, 1}`)
- AdamW optimizer (more stable than Adafactor at low-bit)
- Exponential Moving Average (EMA) of weights for stability
- Weight decay = 0 (to use full quantization range)
- LoRA recovery adapters applied after compression

### Image Resolution Modes (On-Device)

| Mode     | Resolution                      | Image Tokens  | Use Case                              |
| -------- | ------------------------------- | ------------- | ------------------------------------- |
| High-res | 1344×1344 (2×2 tile + overview) | 5 × 144 = 720 | Text-rich images, detailed analysis   |
| Balanced | 672×672 (overview only)         | 144           | General image understanding           |
| Rapid    | 224×224                         | 9             | High-level understanding, low latency |

---

## Server Model (PT-MoE)

### Architecture: Parallel-Track Mixture-of-Experts

Apple describes three differences from a standard MoE:

#### 1. Parallel Tracks

The model is partitioned into **multiple smaller transformers** (tracks). Each track consists of stacked "track blocks." Tracks process tokens **independently**, and synchronization happens only at track block boundaries.

- Reduces synchronization overhead from `2L` (tensor parallelism) to `L/D` (track parallelism)
- With `D=4`: **87.5% reduction** in synchronization overhead

#### 2. Mixture-of-Experts within Tracks

Every other transformer layer replaces the dense FFN with an MoE layer. Experts are **local to their track**, with no expert routing across tracks.

- Top-k routing via grouped GEMM
- Zero token dropping
- Increased sparsity → lower latency at scale

#### 3. Interleaved Global/Local Attention

Repeating pattern within each transformer block:

- **3 local attention layers** with sliding window of **4096** + RoPE positional embeddings
- **1 global attention layer** with **NoPE** (no positional embeddings)

Benefits:

- Better length generalization (no out-of-distribution position issues for long contexts)
- Reduced KV cache size
- Model quality maintained

### Training

- Trained on **8192 v5p Cloud TPU** accelerators (4 × 2048 chip slices) using AXLearn framework
- **13.4T text tokens** with track parallelism crossing no slice boundary
- 93% good output (fault tolerance)
- Compressed to **3.56 bpw** using ASTC (Adaptive Scalable Texture Compression)

### ASTC Compression (Server Only)

- Originally a GPU graphics texture compression format
- Uses fixed-function hardware decompression on Apple GPUs → **zero compute overhead**
- 6×6 blocks (36 weights per block) → 128-bit ASTC values → 3.56 bpw
- HDR-ch mode with min-value subtraction per block
- LoRA adapters recover quality post-compression
- Before ASTC: most significant singular vectors pulled into LoRA adapter; ASTC compresses residuals

---

## Vision Encoders

### On-Device: RW-ViTDet-L (300M params)

- ViTDet with window attention + 3 cross-window global attention layers
- **Register-Window (RW)** mechanism: global register token interacts with local windows before global aggregation
- CLIP contrastive pre-training on 6B+ image-text pairs at 448×448
- Joint training with adaptor module at 672×672
- Vision-language adaptor: transformer layer + linear projection + 3×3 conv → average pooling → 144 fixed image tokens

### Server: ViT-g (1B params)

- Standard Vision Transformer at 1B parameters
- CLIP contrastive pre-training on 6B+ image-text pairs at 448×448
- Joint training with adaptor module
- FLIP masking strategy for training efficiency

---

## Context Windows

### On-Device (Limits)

| Constraint                   | Value                        | Source                  |
| ---------------------------- | ---------------------------- | ----------------------- |
| Context limit                | **4096 tokens**              | TN3193. On version 27 the SDK reports 8,192 on newer devices |
| Token ≈ characters (English) | ~3-4 chars/token             | TN3193                  |
| Token ≈ characters (CJK)     | ~1 char/token                | TN3193                  |
| Max practical characters     | ~14,336 (English)            | Derived                 |
| RAG context budget           | worked out for each question | [Hard Limits](./HARD_LIMITS.md), Context Packing Constraints |

### Server Training Context

The server model was trained on sequences up to **65K tokens** in the context-lengthening stage. That isn't a window an app gets. On version 26 an app has only the on-device model. On version 27 Apple documents a 32K-token window for `PrivateCloudComputeLanguageModel`.

### What Eats Tokens

Everything in a `LanguageModelSession` counts:

- Instructions
- All prior prompts (multi-turn)
- All prior responses
- Tool schemas (names, descriptions, parameter types)
- `@Generable` type schemas
- `@Guide` descriptions
- Tool call inputs and outputs

---

## Compression & Quantization Summary

| Component        | On-Device                    | Server (PCC)                  |
| ---------------- | ---------------------------- | ----------------------------- |
| Decoder weights  | 2-bpw via QAT                | 3.56-bpw via ASTC             |
| Embedding table  | 4-bit via QAT                | 4-bit post-training           |
| KV cache         | 8-bit                        | 8-bit                         |
| Quality recovery | LoRA adapters                | LoRA adapters (SVD-informed)  |
| MMLU impact      | -4.6% regression (67.8→64.4) | -2.3% regression              |
| IFEval impact    | -2.8% regression (85.1→82.3) | +1.1% improvement (89.1→90.2) |

---

## Foundation Models Framework

### What It Provides

- Access to the **~3B on-device model** (version 26)
- **Guided generation** (the `@Generable` macro, with constrained decoding)
- **Tool calling** (the `Tool` protocol, with a guaranteed structure)
- **LanguageModelSession** (append-only, stateful, KV-cache-coupled)
- **Streaming** via snapshots
- **LoRA adapter training** (rank-32, Python toolkit)
- **Speculative decoding** (optional draft model training)
- Xcode playground, profiler, simulator support

### What It Is Designed For

Per Apple:

> "The ~3B language foundation model excels at a diverse range of text tasks like summarization, entity extraction, text understanding, refinement, short dialog, generating creative content, and more."

### What It Is NOT

Per Apple:

> "It is not designed to be a chatbot for general world knowledge."

### Critical Constraints

| Constraint            | Value                                                |
| --------------------- | ---------------------------------------------------- |
| Max tools per session | 3-5 recommended                                      |
| Max response tokens   | Configurable but risky (can truncate)                |
| Adapter rank          | 32 (fixed)                                           |
| Adapter compatibility | **Per base model version**, retrained on updates |
| Background Assets     | Required for adapter distribution                    |

---

## Training Data

### Text Data

- Hundreds of billions of web pages via Applebot
- Licensed publisher data
- Open-source datasets
- Enhanced with headless rendering, JavaScript execution
- LLM-powered content extraction for complex pages
- Model-based filtering (replaced aggressive heuristic rules)
- Extended from 100K to **150K vocabulary tokenizer** for multilingual

### Image Data

- **10B+** image-text pairs (web crawl + alt-text filtering)
- **175M** interleaved image-text documents (550M+ images)
- **294M** public interleaved image-text images
- **5B+** synthetic image-caption pairs (multi-detail-level captioning)
- Text-rich data: PDFs, infographics, tables, charts, manuscripts
- High-quality domain-specific: science, healthcare, specialized fields
- **15 languages** for multilingual OCR

### Post-Training

- Supervised Fine-Tuning (SFT): human demonstrations + synthetic data
- RLHF via RLOO (REINFORCE Leave-One-Out)
- Distributed asynchronous RL infrastructure
- Diverse reward signals: reward model, ground truth verification, code execution, LLM-as-judge
- Novel prompt selection: cohesion-based neighborhood search
- Multilingual data in both SFT and RLHF (80:20 English:multilingual ratio)
- RLHF → 16:9 win/loss over SFT alone

---

## Benchmark Performance

### On-Device vs Competitors

| Model             | MMLU      | MMMLU     | MGSM      |
| ----------------- | --------- | --------- | --------- |
| **AFM On-Device** | **67.85** | **60.60** | 74.91     |
| Qwen-2.5-3B       | 66.37     | 56.53     | 64.80     |
| Qwen-3-4B         | 75.10     | 66.52     | 82.97     |
| Gemma-3-4B        | 62.81     | 56.71     | 74.74     |
| Gemma-3n-E4B      | 57.84     | 50.93     | **77.77** |

The on-device model scores above Qwen-2.5-3B on all three, is close to the other 4B models, and is below Qwen-3-4B on all three.

### Server vs Competitors

| Model          | MMLU  | MMMLU | MGSM  |
| -------------- | ----- | ----- | ----- |
| **AFM Server** | 80.20 | 74.60 | 87.09 |
| LLaMA 4 Scout  | 84.88 | 80.24 | 90.34 |
| Qwen-3-235B    | 87.52 | 82.95 | 92.00 |
| GPT-4o         | 85.70 | 84.00 | 90.30 |

The server model scores below LLaMA 4 Scout, Qwen-3-235B and GPT-4o on all three.

### Post-Compression Quality (Realized Performance)

| Model                 | MMLU (compressed) | IFEval (compressed) |
| --------------------- | ----------------- | ------------------- |
| AFM On-Device (2-bit) | 64.4              | 82.3                |
| AFM Server (3.56-bit) | 79.2              | 90.2                |

---

## What the Model IS and IS NOT

### IS (Designed For)

- Summarization
- Entity extraction
- Text understanding and classification
- Text refinement/rewriting
- Short dialog
- Creative content generation
- Tool calling (structured output)
- Guided generation (constrained decoding)
- Image understanding (3 resolution modes)
- Multilingual OCR (15 languages)

### IS NOT (Do Not Expect)

- General-purpose chatbot
- General world knowledge
- Reasoning over a long context (4096 tokens on version 26)
- Reasoning in several steps across many documents (the token budget is too small)
- Writing code at GPT-4's level
- A cloud API (on version 26 an app can't reach the server model)

---

## Implications for OpenIntelligence

### What This Means for the RAG Pipeline

1. **The window is small.** Every prompt, instruction, tool description, passage and answer has to fit in it. It's 4,096 tokens in Apple's documentation for version 26, and the app reads the size the device reports.

2. **The on-device model in this report has about 3B parameters at 2 bits.** It's good at extracting, summarizing and classifying. It's weaker at reasoning in several steps, at combining many sources and at long analysis.

3. **On version 26 an app can't reach the server model.** The app's whole pipeline ran on the device until 5.2. Since then, on version 27, an answer can go to PCC after you agree.

4. **The app doesn't have full GraphRAG.** That needs entity extraction, relationship extraction, clustering and community summaries, each of them measured. The app has graph-style context packing, names found with `NLTagger` and patterns, and RAPTOR-lite summaries.

5. **Finding passages first suits a small window.** The app cuts documents into passages, finds them by meaning and by keyword, and packs the best ones into the budget. Deep Think and Maximum split a harder question over several sessions.

6. **Names are found without the language model.** The app uses Apple's `NLTagger` and its own patterns, which are fast and use no tokens.

7. **Few tools.** Apple recommends 3 to 5. `FoundationModelToolRegistry.createTools`, the only place tools reach a session, registers six: `retrieve_corpus_evidence`, `inspect_document`, `compare_topic_across_documents`, `get_library_overview`, `count_pattern` and `search_exact_pattern`. `RAGService` drops them all once it has gathered the passages for an answer. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelToolRegistry.swift createTools; FoundationModelSessionFactory.swift; RAGService+QueryContext.swift disableToolsForAssembledContext]`

---

## References

- [arXiv:2507.13575v3, Apple Intelligence Foundation Language Models Tech Report 2025](https://arxiv.org/abs/2507.13575)
- [Apple ML Research Blog: Updates to Foundation Models](https://machinelearning.apple.com/research/apple-foundation-models-2025-updates)
- [TN3193: Managing the on-device foundation model's context window](https://developer.apple.com/documentation/technotes/tn3193-managing-the-on-device-foundation-model-s-context-window)
- [Private Cloud Compute](https://security.apple.com/blog/private-cloud-compute/)
- [Foundation Models Framework](https://developer.apple.com/documentation/foundationmodels)

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, April 2026 Repo Grounding, embeddings. NaturalLanguage is only a legacy fallback in 5.9.** Foundation Models are used for generation, guided output, and tool calling; current embeddings are Core ML/Natural Language based.
- **2026-12-24, Two Models, Not One, what the framework gives developers.** **The Foundation Models framework exposes ONLY the on-device ~3B model to third-party developers.** The server model is used exclusively by Apple's own features via PCC. Direct access to PT-MoE is not available.
- **2026-12-24, Context Windows, the on-device limit.** | Hard context limit           | **4096 tokens**              | TN3193                  |
- **2026-12-24, Context Windows, the RAG context budget (`RAGService+QueryContext.swift` computeContextCharBudget).** | RAG context budget           | ~5,500 chars / ~1,500 tokens | Architecture constraint |
- **2026-12-24, Context Windows, the server model.** The server model was trained on sequences up to **65K tokens** in the context-lengthening stage. However: **Third-party developers have NO access to the server model's context window** - The server model serves Apple's own features via PCC - Only the 4096-token on-device model is exposed through the Foundation Models framework
- **2026-12-24, What the Model IS and IS NOT, the last line.** Cloud API endpoint (no direct server model access)
- **2026-12-24, Implications for OpenIntelligence, item 1.** 1. **4096 tokens is the hard ceiling** — every prompt, instruction, tool schema, context chunk, and response must fit. There is no escape hatch.
- **2026-12-24, Implications for OpenIntelligence, item 3.** 3. **Direct access to PT-MoE is not available** — the server model with its 65K context window and higher quality is Apple-internal only. The entire pipeline runs through the ~3B on-device model.
- **2026-12-24, Implications for OpenIntelligence, item 5. The budget is worked out for each question, and 5,500 characters is not a limit in the code.** 5. **The existing pipeline is correctly architected** — semantic chunking + vector search + BM25 hybrid + context packing into ~5500 chars is the correct approach for a 4096-token model. The multi-session agentic approach (3-50 sessions) matches Apple's recommendations for complex tasks.
- **2026-11-07, Implications for OpenIntelligence, item 7 (also corrected 2026-09-29).** 7. **Tool calling is limited** — Apple recommends 3-5 tools max. ~~The current project has 12+. This requires optimization.~~ Corrected 2026-09-29: `FoundationModelToolRegistry.createTools`, the only place tools reach a session, registers six: `retrieve_corpus_evidence`, `inspect_document`, `compare_topic_across_documents`, `get_library_overview`, `count_pattern` and `search_exact_pattern`. The same file declares twelve `Tool` structs; the other six duplicate registered ones and never run. (Corrected 2026-11-07: the six duplicates were removed in `67977e40` on 2026-10-14; the file now declares the six it registers.) `RAGService` also drops every tool when it has already assembled the retrieved context. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelToolRegistry.swift:329-391 (createTools), with the six Tool structs above it; FoundationModelSessionFactory.swift:32; RAGService+QueryContext.swift:1120-1140]`
- **2026-11-06, April 2026 Repo Grounding, the server model (also corrected 2026-09-29).** ~~The server/PCC model is platform context, not a direct OpenIntelligence server-model dependency.~~ Corrected 2026-09-29: since 5.2 (shipped 2026-09-10), PCC is a direct, optional route on iOS/macOS 27. The session factory builds the session on `PrivateCloudComputeLanguageModel` once the entitlement, availability and quota checks pass; the final answer may go there after consent, and with Private Cloud Compute chosen in the model picker Deep Think and Maximum's reasoning passes may too, behind the same consent check (`RAGService+Agentic.swift:214-220`, the on-device pin that an explicit PCC preference lifts; the code this cited at `AgenticOrchestrator.swift:9000-9014` moved to `AgenticOrchestrator+MultiChain.swift` on 2026-11-05 and was removed with the multi-chain path on 2026-11-06). On iOS/macOS 26 the app stays on device. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelSessionFactory.swift:86-110]` `[evidence_level: artifact_derived, confidence: high, evidence_source: Docs/SHIPPED_CAPABILITIES.json:100-108; Docs/Archive/CHANGELOG_2.0_to_5.2.md:12-25; Docs/PRIVACY_AND_ROUTING.md:7,14,116]`
- **2026-09-29, the opening block.** **Documentation status:** Historical reference, re-dated 2026-09-29. It summarizes Apple's 2025 tech report and the iOS/macOS 26 framework that report describes. Where it says the framework exposes only the on-device model to third parties, and where its implications say 4096 tokens is the only ceiling and the app's whole pipeline runs on the on-device model (items 1 and 3), it describes iOS/macOS 26 and the app before 5.2: iOS/macOS 27 adds `PrivateCloudComputeLanguageModel`, which Apple documents at a 32K-token context, and the app has used it since 5.2 shipped on 2026-09-10. This file does not establish whether the model behind that API is the report's PT-MoE server model. Two app-specific lines are corrected inline (Repo Grounding and implication 7). For current routing read [`Docs/PRIVACY_AND_ROUTING.md`](../PRIVACY_AND_ROUTING.md). Until 2026-09-29 this line said only that the file was historical and not the source of truth for OpenIntelligence v4.1. `[evidence_level: code_verified, confidence: exact, evidence_source: FoundationModelSessionFactory.swift:86-102]` `[evidence_level: artifact_derived, confidence: high, evidence_source: Docs/SHIPPED_CAPABILITIES.json:100-108]` `[evidence_level: documented, confidence: high, evidence_source: https://developer.apple.com/documentation/foundationmodels/adding-server-side-intelligence-with-private-cloud-compute, fetched 2026-09-29]`
- **2026-09-29, April 2026 Repo Grounding, the token budget.** ~~The repo budgets `LanguageModelSession` work at 4096 tokens.~~ Corrected 2026-09-29: on-device work is budgeted from the window the SDK reports, with 4096 as the fallback (`FoundationModelTokenBudget.swift:36-46`).
