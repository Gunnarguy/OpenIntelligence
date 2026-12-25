# Module 12. Verification, grounding, confidence, and abstention

Forty concepts. The nine checks: deterministic gates that read the finished answer and label it, one check by the model since 5.8, and what the app says when an answer doesn't hold up.

## The ladder

**Like you're five.** After the writer finishes, a very grumpy checker reads every sentence and asks: is this actually on one of the cards? Does this number match? Is this even about the same thing? She doesn't change a word. She puts a label on the answer, and she keeps a list underneath of what she could and couldn't find on a card. In the quick mode, if her score for the whole answer is too low, the phone says "I don't have enough to answer that" instead of showing it.

**Like an idiot.** The model can invent. So after it writes, nine rule-based checks run in a fixed order. A: was the search even confident? B: does every claim cite something? C: do the numbers exist in the sources? D: do the sources contradict each other? E: does the answer's meaning stay close to its evidence? F: are quotes real? G: is the output usable? H: does it answer the whole question? I: is the evidence from the right domain? No check changes the answer's words. Claims it can't support are marked as not found in the Fact Check list under the answer (through 5.9 Standard left them off the list), and the answer is labeled. Since 5.8 a tenth check asks the on-device model one thing: does this answer the question? Standard is the mode that can hold an answer back: it does that when a check fails and the overall score is under its bar.

**Like less of an idiot.** The gates work on a structured answer: atomic claims with evidence IDs, which is what makes B mechanically checkable. Three gates are called critical: retrieval confidence, numeric sanity and semantic grounding. That sets a flag which adds the reason to the answer's list of gaps and decides nothing else. Gate E is the interesting one: it embeds the answer and compares it with its best source chunk. The answer has to be at least 80% as close to that chunk as the question is, and no lower than 0.25, and when Gate B supports every claim that settles the 80% part. In Standard, confidence comes from the retrieval scores. In Standard the gates' own score is compared with a bar. Fidelity is a separate label: whether the sources support the visible text, shown as Source-Locked, Partially Supported or Not Enough Evidence. The percentage beside it is the passage match, how close the passages are to the question. Touchy queries (medical, legal, financial, safety, dosage) raise the bars.

**Average Joe.** Why is confidence different from fidelity? Because they answer different questions. Confidence is "how sure is the app overall." Fidelity is "does the text on screen match the sources it cites." A confident answer with low fidelity is exactly the failure the gates exist to catch. Why is "not found" checked too? Because saying something isn't in the documents is itself a claim, and it should not be issued after a shallow miss. And why calibrate at all? Because raw scores from different stages live on different scales and are overconfident; the displayed percentage is a heuristic policy, not a proven probability.

**Dot-connector.** Where the gates sit: once, after the answer is written. A failed gate starts no rewrite. A source-only fallback can construct an extractive answer from source sentences when generative grounding fails, which is why "abstain" isn't the only alternative to a bad answer. An answer-replacement guard stops a later stage from swapping a strong extractive answer for a weaker generated one. And domain isolation compares the question's field with the passages' fields, so shared words across medicine, law and engineering can't pass for evidence. The check on whether the answer answers the question is new in 5.8 and it's the model's: full, partial or none. None marks the answer as not supported. In Standard the check comes before the gates, and anything short of full makes the app write the answer again once and keep the better one.

**Expert.** `VerificationGateService`, an actor. Config: `tauNormal` 0.40 (lowered from 0.55 because keyword-heavy queries carry low semantic scores even when BM25 found the right content), `tauTouchy` 0.55, margin `mu` 0.03, semantic grounding 0.50; touchy categories medical, legal, financial, safety, dosage, drug, medication; strict profile 0.65, 0.75, 0.10, 0.60 with regulatory and compliance added. Gate A: top rerank score ≥ tau; the margin between the first two is recorded and decides nothing. Gate B: each claim cites at least one evidence ID; verdicts supported, partial, unsupported. Gate C: numbers must appear in the candidate set, using the full set rather than the packed context because the model may cite a trimmed chunk; numeric-unit checks compare units and qualifiers. Gate D: contradiction sweep including negation indicators. Gate E: response embedding versus best source, plus topical alignment and relative grounding. Gate F: quote spans exist at the attributed location. Gate G: empty, malformed, repetitive, truncated. Gate H: facets versus claims and missing fields, and it passes by default in Standard, which gives it no answer intent. Gate I: `DomainIsolationService`, with a scientific-domain claim check. `ConfidencePolicyService` resolves thresholds and calibration parameters (slope, intercept, penalties, conservative set) per intent, touchy status and mode; `ConfidenceCalibrationService` applies them; mode bars 0.50, 0.60, 0.80. `SourceOnlyAnswerService` builds extractive fallbacks and verifies absence assertions; for a lookup whose gates did not pass, its two on-device sessions can replace the answer.

What happens to a failure depends on the mode. Standard holds the answer back when reliability mode is off (it is on by default) or the gates' overall score is under the bar, 0.50, or 0.25 for a lookup; otherwise it shows the answer marked Unverified. Deep Think and Maximum have had the gates since 5.7, after the loop and for the label only, with Gate A's floor raised to 0.45 and 0.50. `AnswerResponsivenessJudge` (5.8) is one on-device call over at most 4,000 characters of the answer: `none` lowers the label, `partial` adds a warning. Verified needs all nine gates, at least one supported claim when Fact Check has any, and an answer that answers the question. It drops to partial when only some claims hold, when one gate could not judge, or when only Gate E failed and Fact Check supported at least one claim. `[evidence_level: code_verified, confidence: high, evidence_source: v5.9.0 RAGService+QueryExits.swift:605-634, VerificationOutcome.swift:25-120, AnswerResponsivenessJudge.swift:78-140, RAGService+AnswerResponsiveness.swift]`

**Expert's expert.** The bar for Maximum was 0.98, a number no answer reached; it is 0.80. Neither it nor Deep Think's 0.60 is read any more, because only Standard has the step that compares a score with a bar. The `tauNormal` history (0.55 to 0.40) is the same lesson from the other side: a bar tuned to one query shape starves another. Gate E is the one gate that runs a model, the embedder, and its 0.25 floor is a cosine on the same 384-dimension space the retrieval uses, so a library embedded with a different provider changes what "grounded" means. And the calibration caveat is not decoration: no held-out outcome frequencies have been collected, so an on-screen 80% is a policy output, and saying otherwise when you explain it to somebody would be the kind of claim this app was built to refuse.

## Every concept

### Absence assertion (Core, verified)
- **Idiot:** "it's not in here" has to be earned.
- **Dot-connector:** not-found is a factual claim; it needs broad retrieval and search checks behind it.
- **Expert:** verified before final abstention wording in `SourceOnlyAnswerService`; `AbsenceAssertionTests`.

### Abstention (Core, verified) and Abstention threshold (Core, verified)
- **Idiot:** the app says no rather than guessing, and in Standard there's a bar it has to clear.
- **Dot-connector:** a valid no-answer outcome is what stops every retrieval miss from becoming a hallucination.
- **Expert:** before generation, when the search finds nothing usable; and in Standard after the gates, when a gate failed and the overall score is under the bar, or reliability mode is off. Thresholds from `ConfidencePolicyService`, stricter for touchy queries.

### Answer replacement guard (Core, verified)
- **Idiot:** don't replace a good answer with a worse one.
- **Dot-connector:** multi-stage pipelines can regress after producing a correct extractive answer.
- **Expert:** evaluated when agentic, source-only or formatting paths propose a replacement; `AnswerReplacementGuardTests`.

### Bibliography penalty (Core, verified)
- **Idiot:** the reference list doesn't count as an answer.
- **Dot-connector:** it contains the query terms and the author names and states none of the findings.
- **Expert:** `ReferenceListDetector` output applied during retrieval or verification; `BibliographyPenaltyTests`.

### Calibration caveat (Core, documented) and Calibration parameters (Core, verified) and Confidence calibration (Core, verified) and Confidence policy (Core, verified)
- **Idiot:** the confidence number is adjusted to be more careful, and it's still not a real probability.
- **Dot-connector:** slope, intercept, penalties and a conservative set, chosen per intent, touchy status and mode; applied after verification; never validated against outcome frequencies.
- **Expert:** `ConfidencePolicyService` picks, `ConfidenceCalibrationService` applies; `Docs/EVALS.md` records the caveat.

### Claim verification verdict (Core, verified), Supported claim (Core, verified), Partially supported claim (Core, verified), Unsupported claim (Core, verified)
- **Idiot:** every sentence gets a grade: yes, partly, no.
- **Dot-connector:** one global confidence hides which assertions are reliable; partial keeps useful content while lowering trust; an unsupported claim is listed as not found in your documents from 5.9.1, where Standard took it off the list and named it as a gap through 5.9.
- **Expert:** produced by Gate B, stored per claim on `StructuredAnswer`, shown as Fact Check. The answer's text stays as written.

### Critical gate (Core, verified)
- **Idiot:** three checks are marked as the ones that matter most, and the mark adds a line to the gaps.
- **Dot-connector:** retrieval confidence, numeric sanity, semantic grounding.
- **Expert:** a failed critical gate sets an abstain flag that adds its reason to the gaps. What decides is a gate failing at all, and the overall score.

### DomainIsolationService (Core, verified) and Gate I: Domain Isolation (Core, verified) and Scientific-domain claim check (Conditional, verified)
- **Idiot:** don't let a car manual "support" a medical claim because both say "pressure."
- **Dot-connector:** classifies the question's domain and the passages', and fails when they don't fit; research text gets special handling for methods, results and bibliography language.
- **Expert:** `DomainIsolationService.assess(query:chunks:answerIntent:)`, run with the other gates; it reads the question and the passages, not the claims.

### Evidence-first mode (Core, verified) and Source-only verification (Core, verified) and SourceOnlyAnswerService (Core, verified)
- **Idiot:** the sources are the boss; the writer only rearranges them.
- **Dot-connector:** reverses generate-then-find-citations; the answer must be reconstructible from source sentences; when generation fails, an extractive answer beats a guess.
- **Expert:** `SourceOnlyAnswerService` builds or validates from source sentences, for a lookup whose gates did not pass and as the fallback after a failed generation. When it keeps an answer whose claims it could not support, the answer reads Unverified (5.9).

### Fidelity (Core, verified), Source-Locked (Core, verified), Partially Supported (Core, verified), Not Enough Evidence (Core, verified)
- **Idiot:** the badge: fully backed, partly backed, not enough.
- **Dot-connector:** fidelity is source support specifically, distinct from confidence; the three states expose mixed support instead of one green badge.
- **Expert:** `SourceFidelityStatus` derived after verification.

### Gate A: Retrieval Confidence (Core, verified)
- **Idiot:** was the search good enough to answer from at all?
- **Dot-connector:** no phrasing compensates for an evidence set that never found the answer.
- **Expert:** top rerank ≥ tau (0.40 or 0.55), 0.05 more in Deep Think and 0.10 in Maximum; the margin is information only; marked critical.

### Gate B: Evidence Coverage (Core, verified)
- **Idiot:** does every sentence point at a card?
- **Dot-connector:** an answer can cite globally while individual claims float.
- **Expert:** decomposes into claims; assigns verdicts.

### Gate C: Numeric Sanity (Core, verified) and Numeric-unit verification (Core, verified)
- **Idiot:** the numbers, with their units, must be in the sources.
- **Dot-connector:** 5 mg and 5 mL are not the same; "maximum" versus "typical" changes the claim; a digit change inverts meaning.
- **Expert:** checked against the full candidate set; critical.

### Gate D: Contradiction Sweep (Core, verified)
- **Idiot:** do the sources disagree with each other?
- **Dot-connector:** a high-similarity source can still contradict another.
- **Expert:** includes negation-indicator checks; counts toward the overall score.

### Gate E: Semantic Grounding (Core, verified)
- **Idiot:** does the answer mean what the sources mean?
- **Dot-connector:** token overlap misses paraphrased fabrication; embedding comparison catches drift.
- **Expert:** response embedding versus best source, floor 0.25 and at least 80% as close as the question, plus topical alignment; marked critical; one run of the embedder. When it's the only gate that fails and Fact Check supported at least one claim, the label is partial, not Unverified (5.8).

### Gate F: Quote Faithfulness (Core, verified) and Quote-span verification (Core, verified)
- **Idiot:** if the answer spells out an abbreviation, the documents had better agree.
- **Dot-connector:** a paper can define two abbreviations, and a model can swap them.
- **Expert:** finds "full term (ABBR)" in the answer and compares it with what the passages define. It doesn't check quotation marks.

### Gate G: Generation Quality (Core, verified)
- **Idiot:** is the output even usable?
- **Dot-connector:** grounded but truncated or malformed still fails as a response.
- **Expert:** repetition, in answers of 25 words or more.

### Gate H: Answer Completeness (Core, verified) and Missing-information list (Core, verified)
- **Idiot:** did it answer the whole question, and what's missing?
- **Dot-connector:** partial coverage presented as complete misleads; naming the gap makes a refusal useful.
- **Expert:** three signs (a multi-part question backed by one section, a comparison that covers one side, a short answer to a list question), and it always passes in Standard. Whether the answer answers the question is a separate check by the on-device model (`AnswerResponsivenessJudge`, 5.8); `missing` populated during extraction, completeness and `StructuredAnswer` construction.

### Precision lock (Conditional, verified)
- **Idiot:** when the exact value is nailed, don't let the writer touch it.
- **Dot-connector:** paraphrase degrades exact values.
- **Expert:** triggered by extractive scoring thresholds before synthesis; `EvidenceScoringPolicyService` and `SourceOnlyAnswerService`.

### Raw confidence (Core, verified)
- **Idiot:** the unadjusted score.
- **Dot-connector:** an internal signal from model output, retrieval scores, claim support or extraction strength; not a probability.
- **Expert:** passed to calibration and UI mapping.

### Reliability mode (Core, verified)
- **Idiot:** the "be careful" setting.
- **Dot-connector:** favors grounded fallback, verification and explicit uncertainty over permissive output.
- **Expert:** read by `QueryRuntimeCoordinator`.

### Verification configuration (Core, verified) and VerificationGateService (Core, verified)
- **Idiot:** the rulebook and the checker.
- **Dot-connector:** one centralised threshold bundle so no answer path uses a contradictory standard; the checker sets the label.
- **Expert:** 0.40 / 0.55 / 0.03 / 0.50 default; strict 0.65 / 0.75 / 0.10 / 0.60; an actor that runs once, after the answer is written.

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the opening line.** deterministic gates that decide whether the generated answer is allowed to stand, and what the app says when it isn't.
- **2026-12-24, the ladder, first rung.** Anything that isn't on a card gets crossed out. If too much is crossed out, the phone says "I don't have enough to answer that" instead of guessing.
- **2026-12-24, the ladder, second rung.** Failed claims are removed or marked unsupported. If too little survives, the app abstains. **Corrected 2026-12-24:** (`RAGService+QueryExits.swift:605-634`)
- **2026-12-24, the ladder, third rung, critical gates.** Some gates are critical: retrieval confidence, numeric sanity and semantic grounding can each force abstention alone.
- **2026-12-24, the ladder, third rung, the bar.** Confidence is then calibrated from retrieval scores, gate results and session depth, and compared against a mode-dependent bar.
- **2026-12-24, the ladder, third rung, fidelity.** Fidelity is a separate number: how well the cited sources support the visible text, shown as Source-Locked, Partially Supported or Not Enough Evidence. **Corrected 2026-12-24:** (`SourceFidelityStatus.swift:20-22, :110`; the percentage was renamed in 5.9)
- **2026-12-24, the ladder, Average Joe.** Confidence is "how sure are we overall." **Corrected 2026-12-24:** the wording only.
- **2026-12-24, the ladder, Dot-connector, where the gates sit.** after a draft answer and before it is accepted, sanitised, or replaced.
- **2026-12-24, the ladder, Dot-connector, domain isolation.** And domain isolation runs on claim-evidence pairs so shared words across medicine, law and engineering can't create false support. **Corrected 2026-12-24:** 5.8 added the check (`AnswerResponsivenessJudge.swift`, `VerificationOutcome.swift`).
- **2026-12-24, the ladder, Expert, Gate A.** Gate A: top rerank score ≥ tau and top-one minus top-two ≥ mu. **Corrected 2026-12-24:** (`VerificationGateService.swift:311-338`)
- **2026-12-24, the ladder, Expert, Gate H.** Gate H: facets versus claims and missing fields.
- **2026-12-24, the ladder, Expert, what a failure does.** `SourceOnlyAnswerService` builds extractive fallbacks and verifies absence assertions.
- **2026-12-24, the ladder, Expert's expert.** The bar for Maximum was 0.98 until every Maximum answer failed verification; it is 0.80.
- **2026-12-24, the ladder, Expert's expert, Gate E.** Gate E is the one gate that costs an inference, **Corrected 2026-12-24:** the wording only.
- **2026-12-24, the note after the ladder.** **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):** the ladder above gives the gates more power than the code does. **In plain words, corrected.** The checker reads the finished answer once and puts a label on it. She does not change the words you read and never sends the answer back to be rewritten. The claims she could not match to a passage drop off the fact-check list under the answer. In Standard she holds the answer back only when the strict setting is off or her overall score is low, and otherwise you see the answer marked Unverified. In the shipped 5.6 she never looks at Deep Think or Maximum answers, and from 5.7 she labels them too. **What the code does.** The nine gates run once, after generation, Gate I with the others. A failed gate changes no word of the answer shown and starts no retry, but the claims Gate B could not support leave the structured answer's claim list (under FACT CHECK) and are listed as gaps. Standard abstains only when reliability mode is off (on by default) or the gates' overall confidence is under the mode's bar, which is halved for a lookup with a floor of 0.25, and otherwise shows the answer marked Unverified. The critical gates (A, C, E) set an abstain flag that decides nothing and only adds its reason to the answer's list of gaps. Gate H passes by default in Standard, because Standard gives it no answer intent. Gate I compares the question's domain with the evidence's, not claim-evidence pairs. For a lookup whose gates did not pass, the source-only check (two on-device sessions) can replace the answer. Deep Think and Maximum answers get no gates in the shipped 5.6, and from 5.7 the gates set their label only, Verified when all nine pass, with Gate A's floor raised to 0.45 in Deep Think and 0.50 in Maximum. The 0.60 and 0.80 bars are read only on Standard's abstain path, so the Maximum bar's history above is about a gate step those answers do not reach. `[evidence_level: code_verified, confidence: exact, evidence_source: OpenIntelligence/Services/RAG/Safety/VerificationGateService.swift:63-73, :250-260, :979-990, :1036-1050, OpenIntelligence/Services/RAG/Orchestration/RAGService+QueryAnswer.swift:330, RAGService+QueryExits.swift:596-653, RAGService+QueryAnswer.swift:851-859, :364-387, RAGService+AnswerFinishing.swift:1043-1060, RAGService+QueryPreparation.swift:78, RAGService+AgenticQuery.swift:801-825, RAGService+Generation.swift:979-1027, OpenIntelligence/Core/Models/StructuredAnswer.swift:955-1048, OpenIntelligence/Services/RAG/Tuning/ConfidencePolicyService.swift:26-54, OpenIntelligence/Services/Infrastructure/Configuration/SettingsStore.swift:534-535, the v5.6.0 tag (2bee971)]`
- **2026-12-24, Abstention, Expert.** - **Expert:** before generation, after a critical gate fails, after failed refinement, or at calibration; threshold from `ConfidencePolicyService`, stricter for touchy queries and higher modes.
- **2026-12-24, Abstention, Idiot.** and the bar for that gets higher in the harder modes.
- **2026-12-24, Claim verdicts, two rungs.** - **Dot-connector:** one global confidence hides which assertions are reliable; partial keeps useful content while lowering trust; unsupported must not survive on plausibility. - **Expert:** produced by Gate B, stored per claim on `StructuredAnswer`; unsupported triggers removal, refinement or abstention.
- **2026-12-24, Critical gate, Idiot.** - **Idiot:** some checks can fail the whole answer on their own.
- **2026-12-24, Critical gate, Expert.** - **Expert:** critical status interpreted when gate results are combined.
- **2026-12-24, DomainIsolationService, Dot-connector.** - **Dot-connector:** classifies claim and evidence domains and blocks incompatible support;
- **2026-12-24, DomainIsolationService, Expert.** - **Expert:** runs after evidence mapping, before final verdicts; can remove or abstain on contaminated claims.
- **2026-12-24, Evidence-first mode, Expert.** - **Expert:** resolved before generation by `GroundedAnswerPolicy`; `SourceOnlyAnswerService` builds or validates from source sentences and may replace a failed generative answer before abstention. `GroundedAnswerPolicy` was removed in 5.7 on 2026-10-20: nothing referenced it.
- **2026-12-24, Gate A, Expert.** - **Expert:** top rerank ≥ tau (0.40 or 0.55), margin ≥ 0.03; critical.
- **2026-12-24, Gate D, Expert.** - **Expert:** includes negation-indicator checks; contributes to confidence or abstention.
- **2026-12-24, Gate E, Expert.** plus topical alignment and relative grounding; critical; one inference.
- **2026-12-24, Gate H, Expert.** - **Expert:** facets versus claims; `missing` populated
- **2026-12-24, VerificationGateService, Expert.** an actor that runs after the draft and before acceptance, sanitisation or replacement.
- **2026-12-24, VerificationGateService, Dot-connector.** so no answer path uses a contradictory standard; the checker is the final enforcement boundary.
- **2026-12-24, Gate E and confidence.** it embeds the answer and compares it with its best source chunk; below 0.50 the answer is semantically ungrounded. Confidence is then calibrated from retrieval scores, gate results and session depth.
- **2026-12-24, Gate D.** do the sources disagree with each other or with the answer?
- **2026-12-24, Gate F.** if it's in quotes, it had better be there.
- **2026-12-24, Gate F, the dot-connector.** a fake quote with a real citation is worse than an uncited paraphrase.
- **2026-12-24, Gate F, the expert line.** spans checked at the attributed location or an accepted normalized match; abbreviation cross-contamination handled.
- **2026-12-24, Gate G.** empty, malformed, repetitive, truncated checks over the structure.
- **2026-12-24, Gate H.** facets versus claims, and it passes by default in Standard.
