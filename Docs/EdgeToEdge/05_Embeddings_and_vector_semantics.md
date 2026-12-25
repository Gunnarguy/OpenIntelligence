# Module 05. Embeddings and vector semantics

Thirty-three concepts. Turning meaning into coordinates: the one genuinely strange idea in the app, and the machinery that keeps it honest.

## The ladder

**Like you're five.** Imagine a big map where things that mean the same sit close together. Dog and puppy are neighbors. Dog and tax return are far apart. Every card gets a pin on the map. When you ask a question, your question gets a pin too, and the phone looks at which cards are pinned nearby.

**Like an idiot.** An embedding is a list of 384 numbers that a small model produces from a chunk of text. Those numbers are coordinates. Chunks about similar things get similar coordinates. To search, embed the question the same way and find the closest chunks. That's how "what oil does my car take" finds "SAE 0W-20 synthetic" with zero words in common.

**Like less of an idiot.** The model is IBM's granite-embedding-small-english-r2, run through Core ML on every platform. It reads the tokens and gives one vector for the whole chunk, taken from a special first token that the model was trained to use as its summary, and scales it to length one, all inside the model. Length one matters: comparing two unit vectors is a single multiplication, which makes searching a whole library cheap. A library records a fingerprint of the model, dimension, tokenizer and pooling, and refuses to mix vectors from different fingerprints, because two 384-number lists from two different models are not in the same space and comparing them is meaningless. That's why every library was rebuilt once when 5.8 changed the model.

**Average Joe.** Why 384? It's what this model makes, and it's small enough that a whole library's vectors stay in one file the phone can read without loading it. What is "pooling"? A model like this makes a vector for every token, and something has to turn those into one. This model does it itself, by taking its first token's vector. The one used through 5.7 left it to the app, which averaged the token vectors and had to skip the padding to get it right. Why is "on the Neural Engine" not a true sentence? Because the app can only tell Core ML which processors it's allowed to use, and Core ML decides.

**Dot-connector.** The provider is a protocol, and the fingerprint is the contract. One provider makes the vectors in every library: Core ML with the Granite model. The code has three more. The Core AI one ran a copy of the model used through 5.7 and is retired, so a library that names it is rebuilt with Granite. NLEmbedding (512 dimensions, a different space) is the last fallback if Core ML can't load. The Apple Foundation Models one is a 1,024-dimension placeholder and does nothing. Switching a library between spaces means re-embedding everything, which leaves out files still being imported. The model loads about four seconds after launch, or on the first embed if that comes sooner. The query is embedded with the same provider as the documents, and a semantic query cache can skip that step for a repeated question.

**Expert.** `CoreMLSentenceEmbeddingProvider`: tokenize with the model's byte-level BPE tokenizer, fill the `input_ids` and `attention_mask` arrays at a fixed length of 256 or 512, whichever holds the text, and predict. The graph takes the CLS vector and L2-normalizes it (`poolingRecipe` is `cls-in-graph/l2`), so there's no pooling in Swift. Then validate dimension, finite values, non-empty. Text past 511 tokens and the closing `[SEP]` is cut, and since 5.8 the cut is logged. `makeModels` takes the unit set from `DeviceCapabilityService`'s Compute Profile: for a question, Efficiency and Balanced request `.cpuAndNeuralEngine`, Performance and Full Power request `.all`; during import only Efficiency leaves the GPU out. A CPU-only load is the fallback. Batches over four texts run in a task group of width `embeddingConcurrency` (12 to 64 on iPhone and iPad, up to 128 on a Mac, 2 in the background). `EmbeddingService` is the actor that owns provider selection, loading, validation, batching, caching and errors. `EmbeddingFingerprint` pins provider, model, dimension, tokenizer, pooling. `[evidence_level: code_verified, confidence: exact, evidence_source: v5.9.0 CoreMLSentenceEmbeddingProvider.swift:18-30, 104, 324, 413, 536-537, 630-646; DeviceCapabilityService.swift:929, 986]`

**Expert's expert.** A correction to the word bank. "Neural Engine, status Core" overstates it: the app permits the Neural Engine and nothing places work there, so say "requested." The GPU gets the work when it's allowed to: on an M3 Pro the retired Core AI copy ran on the GPU, and Core ML decides for the current model. Also worth knowing: the code still has a zero-vector fallback for a failed embedding (`EmbeddingService.swift:440-449`), and nothing calls it. A failure is an error. A zero vector that was stored anyway never matches anything by meaning, so that chunk is found by keyword only.

## Every concept

### Apple Foundation Models embedding provider (Dormant, verified as a placeholder)
- **Idiot:** a plug for a future socket. Nothing behind it.
- **Dot-connector:** a 1,024-dimension scaffold that keeps the provider interface ready for an Apple embedding capability that isn't there.
- **Expert:** `AppleFMEmbeddingProvider.swift`; must not be described as a shipped embedder.

### Attention mask (Core, verified)
- **Idiot:** a list of which slots are real words and which are empty filler.
- **Dot-connector:** without it the model would read the filler as text, and the vector would depend on the length of the array instead of the words.
- **Expert:** built with the token IDs into the 256 or 512-length input.

### Attention-masked mean pooling (Historical, through 5.7)
- **Idiot:** average the word vectors, skipping the filler.
- **Dot-connector:** the model used through 5.7 gave a vector per token, so the app had to average them itself, and an average that included the padding gave bad search results.
- **Expert:** gone with that model. Granite takes its own CLS vector inside the graph. `EMBEDDING_MEAN_POOLING_REEXPORT.md` tells the older story.

### Bi-encoder (Core, verified)
- **Idiot:** question and passage are each turned into a pin separately, then compared.
- **Dot-connector:** independent passage vectors can be precomputed once at ingestion, which is what makes searching a corpus feasible on a phone; the cross-encoder in module 08 is the slow, careful opposite.
- **Expert:** the first semantic stage; `CoreMLSentenceEmbeddingProvider` plus `HybridSearchService`.

### Core AI sentence provider (Dormant, retired in 5.8)
- **Idiot:** the old model, run through Apple's newer engine.
- **Dot-connector:** it was the Mac's default in 5.7. Its copy was of the model 5.8 replaced, and there's no Core AI copy of Granite.
- **Expert:** `CoreAISentenceEmbeddingProvider` is still in the source. `EmbeddingService` answers its name with the Core ML provider, and a library built with it is rebuilt.

### Core ML sentence provider (Core, verified)
- **Idiot:** the default reader-into-numbers.
- **Dot-connector:** loads the bundled model, builds the input arrays and runs it; the vector comes out pooled and normalized. Core ML schedules the work across processors.
- **Expert:** `CoreMLSentenceEmbeddingProvider`; compute units from the Compute Profile; loads on first `embed()`.

### Cosine similarity (Core, verified)
- **Idiot:** how close two pins are, as an angle.
- **Dot-connector:** compares direction, not size, so a long chunk and a short chunk about the same thing score alike.
- **Expert:** dot product over the product of norms; with unit vectors it is the dot product alone. `BNNSVectorDatabase`.

### Default embedding model (Core, verified; the word bank calls it the default MiniLM provider)
- **Idiot:** the specific little model the app ships.
- **Dot-connector:** compact, local, fast exact similarity, manageable storage.
- **Expert:** IBM's granite-embedding-small-english-r2 since 5.8, 384 dimensions, through Core ML; provenance in `THIRD_PARTY_NOTICES.md`. MiniLM-L6-v2 through 5.7: it was trained on MS MARCO, whose terms allow non-commercial research only.

### Document-chunk embedding (Core, verified)
- **Idiot:** the pin for each card.
- **Dot-connector:** made once at ingestion from the prefixed text; searched by every later question.
- **Expert:** written after validation, before the document becomes queryable.

### Dot product (Core, verified)
- **Idiot:** multiply matching numbers and add them up.
- **Dot-connector:** with normalized vectors it is cosine similarity, and it maps directly onto Accelerate, BNNS and Metal.
- **Expert:** `vDSP_dotpr` per vector, `vDSP_mmul` for the batch path, Metal kernel at 1,000 or more under the Performance or Full Power Compute Profile. `[evidence_level: code_verified, confidence: exact, evidence_source: BNNSVectorDatabase.swift:975, 1122-1130, 1145, 1158-1165; corrected 2026-09-29 from "Metal kernel above 1,000", which left out the profile]`

### Embedding (Core, verified)
- **Idiot:** the pin.
- **Dot-connector:** a fixed-length numeric representation whose geometry approximates meaning; lets the app find related text under different words.
- **Expert:** 384 floats, produced by `EmbeddingService` for chunks at ingestion and for the query at search time.

### Embedding batch (Core, verified)
- **Idiot:** do several cards at once.
- **Dot-connector:** amortises model setup and uses the matrix hardware properly.
- **Expert:** batches over four texts run in a task group; the batch is as large as the concurrency, 16 at least.

### Embedding concurrency (Support, verified)
- **Idiot:** how many batches run at the same time.
- **Dot-connector:** too few underuses hardware; too many fights Vision for memory.
- **Expert:** `embeddingConcurrency` from `DeviceCapabilityService`: 12 on an A17 Pro, 16 on an A18, 20 on an A19, up to 64 on an iPad with an M chip and up to 128 on a Mac by memory, half that under Efficiency, and 2 during CPU-only background ingestion. `[evidence_level: code_verified, confidence: exact, evidence_source: DeviceCapabilityService.swift:854-886; corrected 2026-09-29 from "2 to 64 by tier"]`

### Embedding dimension (Core, verified)
- **Idiot:** how many numbers are in a pin: 384.
- **Dot-connector:** a mismatch is not a quality difference, it's incompatibility.
- **Expert:** declared by the provider, recorded in metadata, validated on write, read and before search.

### Embedding fingerprint (Core, verified)
- **Idiot:** the map's serial number.
- **Dot-connector:** provider, model, dimension, tokenizer and pooling; vectors with different fingerprints are never compared.
- **Expert:** `EmbeddingFingerprint`, written with library metadata, checked before ingestion, loading, querying and migration. An unknown fingerprint means "do not act," not "mismatched."

### Embedding space (Core, verified)
- **Idiot:** the map itself.
- **Dot-connector:** equal vector length does not mean same map; different models make unrelated geometries at the same dimension.
- **Expert:** a library stays in one space until a full re-embed migrates it.

### Embedding translation target (Conditional, verified)
- **Idiot:** translate a copy before pinning it.
- **Dot-connector:** cross-language retrieval improves when all vectors share a language; the original stays for display.
- **Expert:** `TranslationService` before embedding, only when configured.

### Embedding validation (Core, verified)
- **Idiot:** check the pin isn't broken.
- **Dot-connector:** NaN values, wrong widths and silent truncation all serialize fine and poison every search.
- **Expert:** dimension, finiteness, non-empty; after provider output and at vector-store boundaries.

### EmbeddingProvider (Core, verified)
- **Idiot:** the plug shape every embedder has to fit.
- **Dot-connector:** the library must know exactly which map made its pins while the engine picks any available implementation.
- **Expert:** protocol: model identity, dimension, sequence limit, availability, batching, `embed`.

### EmbeddingService (Core, verified)
- **Idiot:** the manager of the pin-maker.
- **Dot-connector:** one owner for provider selection, loading, validation, batching, caching and errors, so documents and queries can't drift onto different providers.
- **Expert:** a class between chunk or query text and the vector store on both paths.

### L2 norm (Core, verified)
- **Idiot:** the length of the arrow.
- **Dot-connector:** you need it to normalize, and it's stored separately so the batch path can divide after the fact.
- **Expert:** sqrt of the sum of squares; persisted in `_norms.bin`.

### L2 normalization (Core, verified)
- **Idiot:** shrink or stretch every arrow to length one.
- **Dot-connector:** turns cosine into a dot product and keeps providers numerically consistent.
- **Expert:** the last transformation before validation and persistence.

### NLContextualEmbedding provider (Historical, not in 5.9's source)
- **Idiot:** Apple's built-in embedder, a different map.
- **Dot-connector:** the word bank lists it as a 512-dimension option. The app has no such provider now.
- **Expert:** the fallback that exists is the older `NLEmbeddingProvider`, below.

### NLEmbedding provider (Conditional, verified)
- **Idiot:** an older Apple embedder that averages word vectors.
- **Dot-connector:** a fallback where the sentence model is unavailable; also 512 dimensions, also a different map.
- **Expert:** `NLEmbeddingProvider`, 512 dimensions, the last resort when Core ML can't load (`EmbeddingService.swift:217-223`).

### Provider agreement test (Support, verified)
- **Idiot:** a test that two embedders make the same pins.
- **Dot-connector:** a new backend must preserve the space existing libraries expect, not merely compile.
- **Expert:** `EmbeddingProviderAgreementTests`. It compared the Core ML and Core AI copies of the model, and it has skipped itself since 5.8 retired Core AI.

### Query embedding (Core, verified)
- **Idiot:** the pin for your question.
- **Dot-connector:** same provider, same space, made after rewriting and expansion decisions.
- **Expert:** Step 2 of `queryInternal`; skipped on a semantic cache hit.

### Re-embedding (Core, verified)
- **Idiot:** redo every pin with a new map.
- **Dot-connector:** required when model, dimension, tokenizer or pooling changes; partial migration would mix maps.
- **Expert:** a rebuild in `RAGService`, started by you or by the app. Documents that are still importing are left out, and it's refused only when that leaves none.

### Semantic query cache (Support, verified as `semantic_query_cache`)
- **Idiot:** remember the pin for a question you've asked before.
- **Dot-connector:** an exact repeat reuses the vector and the passages it found, so it skips the embedding and the search. Changing the library's documents clears it.
- **Expert:** a SQLite table with a container index; checked before Step 2, updated after success.

### Sentence embedding (Core, verified)
- **Idiot:** one pin for the whole card.
- **Dot-connector:** the model's own summary of the chunk, taken from its first token.
- **Expert:** consumes prefixed, tokenized chunk text; produces the stored vector.

### Special tokens (Core, verified)
- **Idiot:** the "start" and "end" markers the model expects.
- **Dot-connector:** the model was trained with them, and they count against the limit.
- **Expert:** `[CLS]` and `[SEP]`, added by the tokenizer. The model's limit is 512 with them, so 510 for the text.

### Token IDs (Core, verified)
- **Idiot:** the numbers that stand for the words.
- **Dot-connector:** their meaning depends entirely on the tokenizer-model pairing.
- **Expert:** integers into the `input_ids` array, 256 or 512 long.

### Token-state tensor (Core, verified)
- **Idiot:** one vector per word, before they become one.
- **Dot-connector:** it stays inside the current model, which hands the app one finished vector.
- **Expert:** through 5.7 the app received this tensor and averaged it.

### Zero-vector fallback (Dormant, verified)
- **Idiot:** an old plan to put in a blank pin when the pin-maker fails. Nothing uses it.
- **Dot-connector:** a failed embedding is an error now, and an import stops when more than half of its vectors are unusable.
- **Expert:** `EmbeddingService.createFallbackEmbedding` has no caller. `NLEmbeddingProvider` has a method of the same name that does run: it makes a vector from the text's characters when Apple's word vectors know too few of the words.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the zero-vector fallback, rebuilds and the agreement test.** The page said a failed embedding is stored as a zero vector, that a rebuild is blocked during ingestion, that the agreement test validates migrations, that 510 is checked after `[CLS]` and `[SEP]` are added, and that `EmbeddingService` is an actor. Checked in 5.9's `EmbeddingService.swift`, `RAGService+Deletion.swift`, `CoreAISentenceEmbeddingProvider.swift` and `DocumentProcessor+TokenLimits.swift`.
- **2026-12-24, the note under the title.** **Corrected 2026-12-24: the embedder.** Since 5.8 the bundled embedder is IBM's `granite-embedding-small-english-r2`: 384 numbers per passage, through Core ML on every platform, with a byte-level BPE tokenizer, and the sentence vector is the model's own CLS vector, taken inside the model. Where this module says MiniLM, a Core AI copy, a WordPiece tokenizer or averaging the token vectors without a date, it describes 5.7 and earlier. `[evidence_level: code_verified, confidence: exact, evidence_source: EmbeddingService.swift preferredSentenceProviderId, CoreMLSentenceEmbeddingProvider.swift poolingRecipe and modelRevision]`
- **2026-12-24, the ladder, third rung.** **Like less of an idiot.** The model is MiniLM-L6-v2, run through Core ML, or through Apple's newer Core AI path on the 27 operating systems. It reads the tokens, produces one vector per token, and the app averages those (ignoring padding) into one vector for the chunk, then scales it to length one. Length one matters: comparing two unit vectors is a single multiplication, which makes searching a whole library cheap. A library records a fingerprint of the model, dimension, tokenizer and pooling, and refuses to mix vectors from different fingerprints, because two 384-number lists from two different models are not in the same space and comparing them is meaningless.
- **2026-12-24, the ladder, Average Joe.** Why does the phone need to "pool"? Because the model doesn't export a sentence vector, it exports token vectors, and averaging them correctly under the attention mask turned out to be load-bearing; there's a whole engineering doc about re-exporting the model so pooling was right.
- **2026-12-24, the ladder, Dot-connector.** Four providers exist: Core ML MiniLM (default), Core AI MiniLM (default on iOS 27 and macOS 27, same vector space, and saved Core ML defaults are migrated to it), NLContextualEmbedding and NLEmbedding (512-dimension compatibility options, different spaces), and an Apple Foundation Models provider that is a 1,024-dimension placeholder and does nothing. **Corrected 2026-12-24:** (`EmbeddingService.swift:150-226`)
- **2026-12-24, the ladder, Expert.** **Expert.** `CoreMLSentenceEmbeddingProvider`: tokenise, fill three pre-allocated `MLMultiArray` inputs of length 512 (ids, mask, type), predict, mean-pool under the attention mask (an inline vDSP loop, `CoreMLSentenceEmbeddingProvider.swift:386-400`; no `meanPool` function exists since dc3cea69), L2 normalise; validate dimension, finite values, non-empty. `makeModel(computeUnits:)` takes the unit set from `DeviceCapabilityService`'s GPU execution profile: Efficiency and Balanced request `.cpuAndNeuralEngine`; Performance and Maximum request `.all`. Batches over four texts run in a task group of width `embeddingConcurrency` (2 to 64 on iPhone and iPad, up to 128 on a Mac). `EmbeddingService` is the actor that owns provider selection, loading, validation, batching, caching and errors. `EmbeddingFingerprint` pins provider, model, dimension, tokenizer, pooling. `CoreAISentenceEmbeddingProvider` uses Apple's Core AI compilation path and exposes no compute-unit control. The 2026-08-26 fix corrected Maximum from `.cpuAndGPU` (which excluded the Neural Engine) to `.all`. `[evidence_level: code_verified, confidence: exact, evidence_source: CoreMLSentenceEmbeddingProvider.swift:448, 459; DeviceCapabilityService.swift:854-886; corrected 2026-09-29 from "2 to 64 by tier"]`
- **2026-12-24, the ladder, Expert's expert.** **Expert's expert.** Three corrections to the word bank. "Neural Engine, status Core" overstates: five lines in the app permit it, none place work there, and Core AI exposes nothing; say "requested." "Core AI, Conditional" understates: on the 27 systems `SettingsStore` makes it the default and migrates. And the Opus page's "generated on the Neural Engine through Apple's newer on-device inference path" collapses two different providers into one sentence. Also worth knowing: the zero-vector fallback exists so a provider failure doesn't corrupt array shape, which means a zero vector can be persisted and will simply never match anything; validation is what should catch it.
- **2026-12-24, the note after the ladder.** **Since 5.7 (note of 2026-10-12).** Two things in the paragraph above have moved. From 5.7 `SettingsStore` no longer makes Core AI the default everywhere on the 27 systems: `EmbeddingProviderDefaults` gives a new library the Core ML copy on iPhone and iPad and the Core AI copy on macOS 27, and an existing library keeps the copy it was built with. And where the Core AI copy runs is no longer unknown: loading it prints a Neural Engine validation failure, and its rate against CPU-only puts it on the GPU (iPhone 16 Pro Max, 2026-10-10: 88.5 passages a second against 5.4; M3 Pro Mac, 2026-10-12: 4.71 ms a passage against 112.26). The Core ML copy measured 115.8 passages a second on that iPhone with the CPU and Neural Engine. `[evidence_level: measured, confidence: medium, evidence_source: Docs/ai/DECISIONS.md 2026-10-10; CHANGELOG.md 5.7]`
- **2026-12-24, Attention mask.** - **Dot-connector:** without it, pooling would average in the padding and the vector would depend on batch shape instead of text. - **Expert:** built with the token IDs into the 512-length input; reused for masked pooling.
- **2026-12-24, Attention-masked mean pooling.** ### Attention-masked mean pooling (Core, verified) - **Idiot:** average the word vectors, skipping the filler. - **Dot-connector:** the model exports token states, not a sentence vector; correct pooling is load-bearing for retrieval quality. - **Expert:** the inline masked mean-pooling loop in the Core ML provider after inference, before L2 normalisation (`CoreMLSentenceEmbeddingProvider.swift:386-400`; the `meanPool` helper no longer exists); see `EMBEDDING_MEAN_POOLING_REEXPORT.md`.
- **2026-12-24, Core AI sentence provider.** ### Core AI sentence provider (Conditional, default on the 27 systems) - **Idiot:** the same model, run through Apple's newer engine on newer phones. - **Dot-connector:** same 384-dimension space, so no rebuild; the runtime changed, the coordinates didn't. - **Expert:** `CoreAISentenceEmbeddingProvider`; `SettingsStore` defaults to it on iOS 27 and macOS 27 and migrates saved Core ML defaults; exposes no placement control.
- **2026-12-24, Core ML sentence provider.** - **Dot-connector:** loads the bundled model, builds tensors, runs inference, pools, normalises; Core ML schedules the work across processors. - **Expert:** `CoreMLSentenceEmbeddingProvider`; compute units from the GPU profile; loads on first `embed()`.
- **2026-12-24, the default model, heading.** ### Default MiniLM provider (Core, verified)
- **2026-12-24, the default model, Expert.** - **Expert:** MiniLM-L6-v2 through 5.7, IBM's granite-embedding-small-english-r2 since 5.8; 384 dimensions, through Core ML; provenance in `THIRD_PARTY_NOTICES.md`.
- **2026-12-24, Dot product, Expert.** under the Performance or Maximum GPU profile. **Corrected 2026-12-24:** the names since 5.8.
- **2026-12-24, Embedding batch, Expert.** - **Expert:** batches over four texts run in a task group; batch size 8 to 512 by device tier. **Corrected 2026-12-24:** `embeddingBatchSize` is `max(16, embeddingConcurrency)` (`DeviceCapabilityService.swift:687`).
- **2026-12-24, Embedding concurrency, Expert.** 2 to 64 on iPhone and iPad, 4 to 128 on a Mac, by chip and memory, and 2 during CPU-only background ingestion.
- **2026-12-24, NLContextualEmbedding provider.** ### NLContextualEmbedding provider (Conditional, verified) - **Idiot:** Apple's built-in embedder, a different map. - **Dot-connector:** 512 dimensions, a compatibility option, incompatible with MiniLM libraries. - **Expert:** per-library selectable; requires matching fingerprint and a rebuild on change.
- **2026-12-24, NLEmbedding provider, Expert.** - **Expert:** isolated to libraries configured for it.
- **2026-12-24, Semantic query cache, Dot-connector.** - **Dot-connector:** skips the embedding call for repeated normalised questions.
- **2026-12-24, Sentence embedding, Dot-connector.** - **Dot-connector:** a token-level model output isn't searchable as one passage; pooling reduces it.
- **2026-12-24, Token IDs, Expert.** - **Expert:** integers into the 512-length `input_ids` array.
- **2026-12-24, Token-state tensor.** - **Idiot:** one vector per word, before averaging. - **Dot-connector:** what the model actually emits; pooling turns it into one vector. - **Expert:** model output reduced immediately by masked mean pooling.
- **2026-12-24, the dot-connector.** which is blocked while ingestion runs. The model is not loaded at launch; it loads on the first embed.
