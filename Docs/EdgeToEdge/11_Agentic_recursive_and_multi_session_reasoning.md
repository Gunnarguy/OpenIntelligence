# Module 11. Agentic, recursive, and multi-session reasoning

Forty concepts. Thinking in loops: when one pass is not enough, plan, search, read, take notes, search again, write, check.

## The ladder

**Like you're five.** For a hard question, the librarian pulls one big pile of cards, and goes back for more when the first ones are only fair. She reads a few cards, writes a short note, and starts the next few with a clean desk and her notes beside her. When the pile runs out, or she's sure she has every part of the question, she writes the answer from her notes and from the cards the notes point to. If her draft still leaves something open, she goes back to the shelves for a few short trips with a three-minute timer.

**Like an idiot.** Deep Think and Maximum search with several phrasings of your question first, up to five, and merge what they find into one pool. Then they read that pool a few passages at a time. Each round is a fresh conversation with the model: here are the next passages, here's what you found so far, here's what's still open. It stops when the pool runs out, when it's sure and nothing new is turning up, or at a hard cap on rounds. The last step writes the answer from the findings and from the passages themselves. The rounds happen on the phone under the default route, and the write-up can go to the cloud, with the same consent as always.

**Like less of an idiot.** The on-device model is small and so is its window: 8,192 tokens on a Mac or a current iPhone, 4,096 before iOS 27.2.1. It can't read a big pool in one go. So the orchestrator works in sessions, each a fresh window, and carries findings between them instead of the raw transcript. A FactBank beside them holds atomic facts with their sources, and decides what's covered, what's new and when to stop. The first search is graded. An excellent pool runs the full loop, a good one runs the chain of sessions, moderate gets one write-up, and a low one first tries more searches. The app shows what it's doing as named phases: planning, searching, expanding, analyzing, synthesizing, refining, reformulating, verifying.

**Average Joe.** Why the notebook instead of just remembering the conversation? Because remembering the conversation is exactly what overflowed: the transcript carried between sessions hit 4,521 tokens on a 4,096 limit and the final draft failed. Why no tools inside the sessions? Same reason: tool schemas cost tokens and tool outputs land in the transcript. Why does the last step read passages again? Because notes lose the exact words and numbers. Through 5.7 the write-up saw only the notes, and since 5.8 it reads the passages they cite as well. Why a wall clock? Only the research rounds after a draft have one, 180 seconds, because each of them searches again.

**Dot-connector.** Three things to hold together. First, the searches happen before the sessions, through module 08's pipeline, once per phrasing, with one more when the first results are only good or fair. The sessions don't search. Second, there are two call sites for recursive research, both after a draft exists, with different iteration caps (five and three), and the only way to know which ran is the denominator in the log's iteration counter; guarding one of them is not guarding both. Third, the loop's stopping target (0.98 for unlimited) is a different number from the mode's verification bar (0.80 for Maximum): one says when to stop reading. The other is read only on Standard's abstain path, so for a Deep Think or Maximum answer the nine gates decide the label.

**Expert.** The run starts because the mode is Deep Think or Maximum or the person pressed Go Deeper. A planning call decides whether documents are needed. A lookup can be answered by the extractor before any session. Up to 5 search phrasings go through module 08's pipeline, the first alone and then two at a time, and are fused into 20 passages, graded, widened by cross-references and graded again.

Deep Think takes `optimizedAgenticConfig()`: 12 to 32 steps by memory, a 0.95 target, the same on every supported device since 5.8. Its chain cuts every session's window from that one pool before session 1: 4 passages on a 4,096-token window and up to 7 on 8,000 or more, whole passages within 3,200 tokens, with 700 tokens out. It runs at most 8 sessions, and fewer when the pool runs out of distinct windows (5 for 20 passages). It can stop from the fifth session when confidence, sub-question coverage and novelty all say so, or earlier when the model writes ANSWER COMPLETE or NOT FOUND IN DOCUMENTS. Each session carries PRIOR FINDINGS, STILL UNANSWERED and a SESSION OBJECTIVE.

Its last step (5.8) reads the passages the findings cite, then other passages it read, beside the notes. The budget is the window less 1,500 tokens for the answer, 450 for the prompt and 256 for safety, which is 1,890 tokens on a 4,096 window and 5,986 on 8,192, and the notes get at most 35% of it. It writes from the notes alone when tokens can't be counted, when nothing fits, or when the picker sends sessions to Private Cloud Compute.

`executeRecursiveResearch` has a time budget of 180 s and a default of 7 iterations; its call sites pass 5 (a draft that reads like a miss or leaves parts open) and 3 (the check after it). The check, `runVerificationLoop`, compares words with no model call, and since 5.8 it retries once at most.

Maximum takes `unlimited`: a 0.98 target and up to 50 sessions scaled to the pool at three passages a session. On an excellent pool it runs its own loop, which never searches again. Its last step reads the top retrieved passages in their own words, up to 3,200 tokens, beside the FactBank, and since 5.8 there's no separate refinement pass after it. On a good pool it runs Deep Think's chain and writes from the findings alone. Helper calls run at temperature 0.7, and sessions at the adaptive profile's or 0.5. Under Hybrid the sessions are pinned to the device and the write-ups go through the post-retrieval planner. With Private Cloud Compute picked in the model picker the sessions can go too. The nine gates then label the answer. `[evidence_level: code_verified, confidence: high, evidence_source: v5.9.0 SessionEvidencePlan.swift:183, AgenticOrchestrator+ReasoningChain.swift:1122-1216, 1268-1283, 1413-1501, AgenticOrchestrator+Maximum.swift:1420-1612, AgenticOrchestrator+Research.swift:64-68, DeviceCapabilityService.swift:1219-1237, RAGService+Agentic.swift:396]`

**Expert's expert.** Recorded hazards in the source, all now fixed but worth knowing because they are the shape of what goes wrong here: citations resolved against the wrong array for the life of the chain; a shorter re-ordered list turning citations past its end into dangling references; a fabricated 0.70 match score hardcoded on the audit snapshot rather than measured, confirmed as exactly 0.7 on all 82 rows of one Deep Think run; the lost-in-middle reorder that interleaves the ranked set so the array reaching the chain is not in rank order. The bank's "Self-RAG" is real code: `runVerificationLoop` with `verifySelfRAG`, a check of words and citations with no model call. And "standard reasoning chain" is a developer setting, off by default, that runs Deep Think's chain inside a Standard answer; it is easy to mistake for the agentic loop in logs.

## Every concept

### Agentic configuration (Conditional, verified)
- **Idiot:** the rules of the loop: how many rounds, how confident, how long.
- **Dot-connector:** an open-ended model loop needs deterministic bounds for battery, heat and quota.
- **Expert:** `AgenticConfig` resolved from mode, device policy and user action before the first step.

### Agentic phase (Conditional, verified) and ThinkingEvent (Support, verified) and Reasoning trace (Support, verified)
- **Idiot:** the loop tells you what it's doing: planning, searching, reading, writing.
- **Dot-connector:** explicit phases make the loop observable and let policy control what's legal next; typed events keep the screen in step with the loop without parsing logs.
- **Expert:** `ThinkingEvent` with phase, title, detail, counters, confidence; emitted through the SDK.

### AgenticOrchestrator (Conditional, verified)
- **Idiot:** the loop's brain.
- **Dot-connector:** planning, retrieval, assessment, reformulation, fact accumulation, synthesis, refinement, verification.
- **Expert:** 8,967 lines across 8 files at 5.9; replaces the single-pass path in Deep Think, Maximum and Go Deeper runs.

### Analyzing phase (Conditional, verified)
- **Idiot:** read what you found.
- **Dot-connector:** extract facts, resolve sources, name what's missing; quantity is not completeness.
- **Expert:** after retrieval and expansion; decides synthesise, reformulate or search again.

### ChainLink (Historical, removed in 5.7)
- **Idiot:** a small note passed from one round to the next.
- **Dot-connector:** the type was written and nothing used it. What crosses sessions is the text of the earlier findings, the open sub-questions and an objective.
- **Expert:** it was in `RAGStructuredResponse` until 2026-11-06.

### Convergence (Conditional, verified) and Evidence-driven stopping (Core, verified)
- **Idiot:** stop when nothing new is turning up.
- **Dot-connector:** coverage, confidence, novelty, contradictions and improvement decide, not a fixed count.
- **Expert:** `AgenticPolicyService` after each pass; can end the loop before the cap.

### Conversation summary (Conditional, verified) and ConversationMemoryService (Conditional, verified) and Memory turn limit (Core, verified)
- **Idiot:** the app remembers the gist of the chat so far, up to a point.
- **Dot-connector:** follow-ups need prior entities and constraints; the whole history would eat the window; the rewrite reads three turns at most.
- **Expert:** consulted before rewriting, updated after answers; `RAGQualityMode` names 5, 10 and 20, and the rewrite caps them at 3.

### Coverage map (Conditional, verified)
- **Idiot:** a checklist of the question's parts.
- **Dot-connector:** the loop needs a concrete definition of "done."
- **Expert:** updated after each fact-analysis pass, checked before synthesis.

### Critique step (Conditional, verified) and Refining phase (Conditional, verified) and Self-RAG (Conditional, design label)
- **Idiot:** read your own draft, find the weak spots, fix them.
- **Dot-connector:** targeted repair beats restarting; this is what the bank calls Self-RAG.
- **Expert:** Self-RAG is `runVerificationLoop` with `verifySelfRAG`, words and citations compared with no model call, one retry through research at most since 5.8. The critique, another word check, runs only for a question that needs no documents (`AgenticOrchestrator+SelfRAG.swift`).

### Default, Fast, Thorough, Unlimited agentic profiles (Conditional, verified)
- **Idiot:** four gears, and only the last one drives a mode.
- **Dot-connector:** fast 2 steps, default 5, thorough 8, unlimited 50; confidence targets 0.70, 0.85, 0.95, 0.98; escalation floors 0.25, 0.35, 0.45, 0.50.
- **Expert:** `AgenticConfig`. Maximum takes unlimited. Deep Think takes `DeviceCapabilityService.optimizedAgenticConfig()`, 12 to 32 steps and 0.95. Default and thorough drive no mode, and fast runs only on a device without Apple Intelligence and in Standard's developer-forced chain.

### Evidence gap (Conditional, verified)
- **Idiot:** the specific thing still missing.
- **Dot-connector:** naming the gap makes the next search targeted.
- **Expert:** from evidence assessment; becomes the next reformulation or subquery.

### EvidenceThread (Core, verified)
- **Idiot:** a saved conversation, per library.
- **Dot-connector:** the user-visible thread persists separately from transient model sessions.
- **Expert:** `EvidenceThread` model, `EvidenceThreadStore`; loaded before memory processing.

### Expanding phase (Conditional, verified)
- **Idiot:** pull in the neighbors.
- **Dot-connector:** the first hit is usually an anchor, not the whole answer.
- **Expert:** cross-references for every pool. For a moderate or low pool only, a "graph expansion" asks the model to name up to 3 entities and searches each (`AgenticOrchestrator+Retrieval.swift`).

### Fact (Conditional, verified), Fact deduplication (Conditional, verified), Fact provenance (Conditional, verified), FactBank (Conditional, verified)
- **Idiot:** the notebook, one fact per line, each with where it came from, no repeats.
- **Dot-connector:** atomic facts can be deduplicated, checked for contradictions and mapped to sources; repeats raise confidence instead of consuming state.
- **Expert:** in Deep Think the bank never reaches a prompt: it decides coverage, novelty and stopping, and the write-up reads the findings and the passages they cite. Maximum reads the bank into its running answers and its final write-up, beside the top passages (`AgenticOrchestrator+Maximum.swift`).

### Hard session cap (Core, verified)
- **Idiot:** an absolute maximum number of rounds.
- **Dot-connector:** protects battery, heat, latency, quota and cancellation even if convergence never comes.
- **Expert:** checked before each session; 50 for unlimited, scaled to the pool, and 8 for Deep Think, where the distinct windows usually end it first.

### LLM call count (Support, verified) and Reasoning-chain token total (Support, verified)
- **Idiot:** how many times the model was asked, and how many tokens that cost in total.
- **Dot-connector:** the size of one session's window says nothing about the whole answer's cost.
- **Expert:** accumulated in `RAGService`, stored in audit metadata.

### Planning phase (Conditional, verified)
- **Idiot:** decide what to look for before looking.
- **Dot-connector:** searching before defining requirements finds relevant passages that still don't answer.
- **Expert:** first phase; identifies subquestions and an initial strategy.

### ReasonedInsight (Historical, removed in 5.7) and ReasonedSynthesis (Historical, removed in 5.7)
- **Idiot:** the note from a reading round, and the final write-up.
- **Dot-connector:** typed forms for both, which nothing used. The sessions and the write-ups are plain text.
- **Expert:** they were in `RAGStructuredResponse` until 2026-11-06.

### Reasoning session (Conditional, verified)
- **Idiot:** one fresh conversation with the model, for one job.
- **Dot-connector:** fresh sessions avoid overflow and separate assessment from answer writing.
- **Expert:** one `LanguageModelSession` per objective; sequential or conditional.

### Recursive RAG (Conditional, verified)
- **Idiot:** several small reads instead of one giant one.
- **Dot-connector:** many small sessions can collectively read more than one can, if only condensed state moves forward.
- **Expert:** `executeRecursiveResearch`, only after Deep Think's chain, on an excellent pool whose coverage fell short or whose draft reads like a miss, and in the Self-RAG retry. Maximum never runs it.

### Reformulating phase (Conditional, verified)
- **Idiot:** ask it differently.
- **Dot-connector:** repeating a failed search can't find a new neighbourhood.
- **Expert:** after gap analysis, before a new search pass.

### Searching phase (Conditional, verified)
- **Idiot:** go look.
- **Dot-connector:** hybrid retrieval for each phrasing of the question, before any session.
- **Expert:** module 08's pipeline, once per search phrasing before the sessions, up to 5, again when the first results grade below excellent, and in research rounds.

### Standard reasoning chain (Conditional, verified)
- **Idiot:** a developer setting that puts Deep Think's chain inside a normal answer.
- **Dot-connector:** bounded, no open-ended retrieval loop; easy to mistake for the agentic path in logs.
- **Expert:** `forceReasoningChain`, off by default; it runs the chain on the `fast` configuration (`RAGService+QueryAnswer.swift:787-790`).

### Synthesizing phase (Conditional, verified)
- **Idiot:** write the answer.
- **Dot-connector:** only after coverage or stopping policy says there's enough.
- **Expert:** Deep Think's reads the findings and the passages they cite. Maximum's reads the FactBank and the top passages. When a Private Cloud Compute plan writes it, the evidence is an envelope minimized from the passages, at most 12,000 characters.

### Verifying phase (Conditional, verified)
- **Idiot:** check it.
- **Dot-connector:** more model calls don't make an answer trustworthy; the gates still run.
- **Expert:** the nine gates run once after the loop and set the label only, Verified when all nine pass with Gate A's floor raised by the mode: no repair, no abstention (`ConfidencePolicyService.swift`).

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, the ladder, first rung.** **Like you're five.** For a hard question, the librarian doesn't grab one pile and write. She makes a plan, looks, writes down what she found on a notepad, decides what's still missing, looks again, and only writes the answer when the notepad has enough. She has a timer, and she stops when it rings.
- **2026-12-24, the ladder, second rung.** **Like an idiot.** Deep Think and Maximum run the whole search-and-read pipeline in a loop. Each round: pick a sub-question, search, read the results, add facts to a notebook, ask "is that enough?" If not, rewrite the question or split it and go again. It stops when it's confident, when new rounds find nothing new, when 180 seconds are up, or when it hits a hard cap on rounds. All the thinking happens on the phone. Only the final write-up can go to the cloud, with the same consent as always.
- **2026-12-24, the ladder, third rung.** **Like less of an idiot.** The on-device model has a 4,096-token window and it's a small model. It cannot answer a multi-hop question in one shot. So the orchestrator works in sessions, each a fresh window, and carries a FactBank between them: atomic, source-backed facts with provenance, deduplicated, instead of the raw transcript. Escalation into the loop is decided by measured retrieval quality against a profile threshold, not by guessing complexity up front. There are four profiles with a step cap, a confidence target and an escalation threshold each. The loop has named phases (planning, searching, expanding, analyzing, synthesizing, refining, reformulating, verifying) that the UI shows as thinking events.
- **2026-12-24, the ladder, Average Joe.** Why disable tools inside Maximum's sessions? Same reason: tool schemas cost tokens and tool outputs land in the transcript. Why a wall clock? Because thermal will stop a phone before the maths does, and the source says so in a comment.
- **2026-12-24, the ladder, Dot-connector.** First, the loop reuses module 08 for every search; nothing new happens at retrieval, only more of it, driven by evidence gaps. Second, there are two call sites for recursive research
- **2026-12-24, the ladder, Dot-connector, the two numbers.** one says when to stop searching, the other says whether the answer may stand.
- **2026-12-24, the ladder, Expert.** **Expert.** `AgenticConfig` profiles: fast (2 steps, 0.70 confidence, escalate below 0.25), default (5, 0.85, 0.35), thorough (8, 0.95, 0.45), unlimited (50, 0.98, 0.50). Retrieval quality is scored after each expansion; lexical relevance under 0.10 with an invalid semantic intent is a hard exit; semantic mismatch downgrades to moderate through `AgenticPolicyService`. `executeRecursiveResearch`: default max iterations 7, time budget 180 s, per-iteration decision over accumulated context with actions search or answer; call sites pass 5 (fallback on a reasoning miss) and 3 (verification-loop retry). Reasoning chain sessions: light 3, standard 4, deep 5, unlimited 50, each a 4,096-token window; rotating contexts with stride equal to chunks per session. True unlimited reasoning: target 0.98, max 50 sessions scaled to the evidence pool at three chunks per session, FactBank decomposition into subquestions, running synthesis, termination on target, saturation, cancellation or cap, tools disabled inside sessions. Internal calls set `executionContext = .onDeviceOnly`, `allowPrivateCloudCompute = false`, temperature 0.7. Final synthesis goes through `generateWithProperConsent`, which calls the post-retrieval planner. Memory turn limit by mode: roughly 5, 10, 20. Conversation memory summarises older turns. **Corrected 2026-12-24:** 5.8 replaced the per-chip settings and changed both last steps.
- **2026-12-24, the ladder, Expert's expert.** The bank's "Self-RAG" is a design label, not a distinct service; the behaviour is the critique and refine phases plus the gates. And "standard reasoning chain" means a bounded multi-step path inside some Standard answers that does not invoke the full orchestrator; it is easy to mistake for the agentic loop in logs.
- **2026-12-24, the note after the ladder.** **Corrected 2026-10-20 against the working tree (`b868fc0` plus the 5.7 work in progress):** the ladder above describes a loop that does not run that way, in plain words first.
- **2026-12-24, the note after the ladder, in plain words.** **In plain words, corrected.** The librarian pulls one pile of cards, once, at the start. She does not go back to the shelves between rounds. Each round she reads the next few cards from that same pile, writes a short note, and starts the next round with a clean desk and her notes. She stops when the pile runs out, or when she is sure, has covered every part of the question and is learning nothing new, all at once. Only after she has written a draft, and only if it leaves parts of the question open, does she go back to the shelves, for a few short trips with a 3-minute timer. For a question that asks for one exact value, she may copy the value straight from the source and never start the rounds at all.
- **2026-12-24, the note after the ladder, what the code does.** **What the code does.** The loop starts because the person chose Deep Think or Maximum or pressed Go Deeper. Planner escalation is off while Apple's model writes the answers. An on-device planning call, a guided generation with a heuristic plan as its fallback, decides whether documents are needed. A lookup can be answered by the extractor before any session, with no model call of its own and no gates. Retrieval runs once, before the sessions: up to 5 search phrasings each go through module 08's pipeline, fused into 20 passages, graded, widened by cross-reference resolution and graded again, and only an excellent or good grade enters a chain (moderate gets one synthesis, and low first tries speculative candidates, the best of which can be the answer). Deep Think's chain cuts every session's window from that one pool before session 1, 4 passages on a 4,096-token window and up to 7 on 8,000 or more, sized from the window the device reports where the OS can count tokens, with extracted sentences as the fallback. It runs at most 8 sessions on every device, and fewer when the pool runs out of distinct windows (5 for 20 passages). It stops then, or before a session from the fifth when confidence, sub-question coverage and novelty exhaustion all clear at once, or when the model writes ANSWER COMPLETE or NOT FOUND IN DOCUMENTS from the second session, or when a session still fails after its retries. The 180 seconds bound only the research rounds after the chain, and nothing in the loop reads the thermal state. Sessions carry PRIOR FINDINGS (up to 1,200 characters), STILL UNANSWERED (up to 3 open sub-questions) and a SESSION OBJECTIVE, and the FactBank's text reaches a prompt only in Maximum. Tools are off in every Deep Think and Maximum session and synthesis. Under the default Hybrid route the sessions are pinned to the device and the syntheses can be planned to Private Cloud Compute, and with Private Cloud Compute picked in the model picker the sessions can go too. Deep Think does not use the four profiles: it takes the device's configuration (A17 Pro 5 steps and 0.85, A18 8 and 0.90, A19 10 and 0.92, the ultra tier 12 to 32 by memory and 0.95, where the ultra tier is a Mac from the M2 or the M1 Ultra, an iPad Pro from the M2 or an iPhone from the A20), and Maximum takes unlimited. Maximum's own loop reads 3 unread passages a session and never searches again, because its re-retrieval branch cannot be reached. The helper calls run at temperature 0.7, and the sessions at the adaptive profile's temperature or 0.5. Self-RAG is real code (`runVerificationLoop`): a lexical relevance score and a citation score (a citation counts when its passage holds at least 30 percent of the words of 4 or more letters in the 50 characters before it), with no model call, and at most 2 retries through research, since the third retry verdict ends it. It does not run when research has replaced the synthesis. The nine gates do not run on these answers in the shipped 5.6, and from 5.7 they set the label only, Verified when all nine pass. The standard reasoning chain runs only with the developer setting `forceReasoningChain` on, and it then runs Deep Think's chain on the `fast` configuration. `Docs/CANONICAL_OPENINTELLIGENCE_SOURCE_OF_TRUTH.md`, section 19, has every number with its file and line. `[evidence_level: code_verified, confidence: exact, evidence_source: OpenIntelligence/Services/Agentic/AgenticOrchestrator.swift:138-146 and AgenticOrchestrator+SelfRAG.swift:200-218 (the planning call), AgenticOrchestrator.swift:362-377 (cross-references), :385-984, :884-910 (speculative candidates), AgenticOrchestrator+Retrieval.swift:785-1139, AgenticOrchestrator+Research.swift:64, AgenticOrchestrator+SelfRAG.swift:468-704, :855-924 (citations), AgenticOrchestrator.swift:621 and :640 (research returns before the check), AgenticOrchestrator+ReasoningChain.swift:303-628, :623-830 (retries and a failed session), :839-849, AgenticOrchestrator+Maximum.swift:724-825, AgenticOrchestrator+MultiChain.swift:177-217, RAGService+Agentic.swift:27-81, :87-228, OpenIntelligence/Services/Query/Analysis/QueryExecutionPlannerService.swift:75-103 and :355-455, OpenIntelligence/Services/RAG/Tuning/AgenticPolicyService.swift:294-332, OpenIntelligence/Services/RAG/Orchestration/RAGService+AgenticQuery.swift:124-300, RAGService+AgenticQuery.swift:426-435, RAGService+AgenticQuery.swift:801-825, RAGService+QueryAnswer.swift:649-694 and RAGService+QueryPipeline.swift:655, OpenIntelligence/Services/RAG/Orchestration/QueryRuntimeCoordinator.swift:202-229, OpenIntelligence/Services/Infrastructure/Monitoring/DeviceCapabilityService.swift:1063-1111 and :1115-1530 (the tier tables)]`
- **2026-12-24, ThinkingEvent, Dot-connector.** keep the UI honest without parsing logs **Corrected 2026-12-24:** the wording only.
- **2026-12-24, AgenticOrchestrator, Expert.** 8,587 lines across 8 files after the 2026-11-05 split; replaces the single-pass path in Deep Think, Maximum, forced and escalated runs.
- **2026-12-24, AgenticOrchestrator, Dot-connector.** - **Dot-connector:** planning, repeated retrieval, assessment, reformulation,
- **2026-12-24, ChainLink.** ### ChainLink (Conditional, verified) - **Idiot:** a small note passed from one round to the next. - **Dot-connector:** reasoning, condensed insight, next focus, cumulative confidence; a bounded state instead of a transcript. - **Expert:** structured output in `RAGStructuredResponse`; produced by one session, consumed by the next. **Corrected 2026-10-20:** the type was defined and referenced nowhere, so read it as Dormant. What crosses sessions is the prose of earlier insights (`Core/Models/RAGStructuredResponse.swift@b914298b:278`). (Removed 2026-11-06: it had no reader; the type no longer exists.) `[evidence_level: code_verified, confidence: exact, evidence_source: grep -rwE 'ChainLink|ReasonedInsight|ReasonedSynthesis|ReasonedAnswer' OpenIntelligence: no hits after removal]`
- **2026-12-24, Self-RAG, Expert.** - **Expert:** after synthesis, before refinement or abstention; can precede another verification pass. **Corrected 2026-10-20:** the critique, a word check with no model call, runs only on the path for a question that needs no documents (`AgenticOrchestrator+SelfRAG.swift:136` and `:221-263`). Self-RAG is a real check, `runVerificationLoop` with `verifySelfRAG`, lexical and with no model call (`:468-692`).
- **2026-12-24, the four profiles, Idiot.** - **Idiot:** four gears.
- **2026-12-24, the four profiles, Expert.** - **Expert:** `AgenticConfig` in `AgenticOrchestrator`; unlimited carries the "thermal will stop us first" comment. **Corrected 2026-10-20:** only unlimited drives a mode (Maximum). Deep Think takes `DeviceCapabilityService.optimizedAgenticConfig()` instead, default and thorough drive no mode, and fast runs only on a device without Apple Intelligence and in Standard's developer-forced chain (`RAGService+AgenticQuery.swift:426-435`, `DeviceCapabilityService.swift:1063-1111`, `RAGService+Agentic.swift:32`).
- **2026-12-24, Expanding phase, Expert.** - **Expert:** parents, siblings, cross-references, entities, graph neighbours, broader candidates. **Corrected 2026-10-20:** the entity index is never filled. The agentic "graph expansion", for a moderate or low pool only, asks the model to name up to 3 entities and searches each (`AgenticOrchestrator.swift:328-343`, `AgenticOrchestrator+Retrieval.swift:1403-1474`).
- **2026-12-24, FactBank, Dot-connector.** repeats raise confidence instead of consuming state; the bank is what makes fresh sessions possible. **Corrected 2026-12-24:** in Deep Think the findings carry the state, not the bank.
- **2026-12-24, FactBank, Expert.** - **Expert:** initialised after planning, updated after analysis, consumed by final synthesis; provenance reused for citations. **Corrected 2026-10-20:** in Deep Think the bank is never put into a prompt. It holds at most 1,500 characters and decides coverage, novelty and stopping, and the final synthesis reads the findings instead. Only Maximum reads the bank into its running answers and final synthesis (`AgenticOrchestrator+Maximum.swift:99`, `:1310`, `:1370`, `AgenticOrchestrator+ReasoningChain.swift:1197-1274`).
- **2026-12-24, Hard session cap, Expert.** - **Expert:** checked before each session; 50 for unlimited, scaled to the pool. **Corrected 2026-10-20:** for Deep Think the cap is min(8, sessions + 4), which is 8 on every device, and the distinct windows usually end it first (`AgenticPolicyService.swift:304`, `AgenticOrchestrator+ReasoningChain.swift:460`).
- **2026-12-24, LLM call count, Dot-connector.** - **Dot-connector:** one 4,096 window per session says nothing about the whole answer's cost. **Corrected 2026-10-20:** the window is the one the device reports, 4,096 on the owner's iPhone and 8,192 on his Mac.
- **2026-12-24, ReasonedInsight and ReasonedSynthesis.** ### ReasonedInsight (Conditional, verified) and ReasonedSynthesis (Conditional, verified) - **Idiot:** the note from a reading round, and the final write-up. - **Dot-connector:** insight: analysis, one key point, discovered terms, confidence. Synthesis: key points, confidence, sources, reconciled rather than concatenated. - **Expert:** structured types in `RAGStructuredResponse`. **Corrected 2026-10-20:** both were defined and referenced nowhere, so read them as Dormant. The syntheses write plain text. (Removed 2026-11-06: neither had a reader; `Core/Models/RAGStructuredResponse.swift@b914298b:238-278` held them and neither type exists now.) `[evidence_level: code_verified, confidence: exact, evidence_source: grep -rwE 'ChainLink|ReasonedInsight|ReasonedSynthesis|ReasonedAnswer' OpenIntelligence: no hits after removal]`
- **2026-12-24, Recursive RAG, two rungs.** - **Idiot:** several small searches and reads instead of one giant one. - **Dot-connector:** many 4,096-token sessions
- **2026-12-24, Recursive RAG, Expert.** - **Expert:** begins after planning, ends with synthesis over accumulated state; `executeRecursiveResearch` with its two call sites. **Corrected 2026-10-20:** the research rounds run only after Deep Think's chain, on an excellent pool whose coverage fell short or whose answer reads like a miss, and in the Self-RAG retries. Maximum never runs them (`AgenticOrchestrator.swift:527-633`, `AgenticOrchestrator+SelfRAG.swift:547`).
- **2026-12-24, Searching phase, Dot-connector.** - **Dot-connector:** hybrid retrieval for the current sub-question; grounded before claims.
- **2026-12-24, Searching phase, Expert.** - **Expert:** module 08's pipeline invoked per sub-question. **Corrected 2026-10-20:** it is invoked once per search phrasing before the sessions, up to 5, and again only in research rounds. Sessions do not search.
- **2026-12-24, Standard reasoning chain, Idiot.** - **Idiot:** a little bit of structured thinking inside a normal answer.
- **2026-12-24, Standard reasoning chain, Expert.** - **Expert:** in `RAGService` after context selection, before verification. **Corrected 2026-10-20:** it runs only when the developer setting `forceReasoningChain` is on, off by default, and it then runs Deep Think's chain on the `fast` configuration (`RAGService+QueryAnswer.swift:649-694` and `RAGService+QueryPipeline.swift:655`, `RAGService+Agentic.swift:27-81`).
- **2026-12-24, Synthesizing phase, Expert.** - **Expert:** consumes the FactBank; goes through the post-retrieval plan. **Corrected 2026-10-20:** Deep Think's synthesis reads the sessions' findings (at most 3,000 characters) and, on the device, no passages, and Maximum's reads the FactBank and recent insights. Both go through the post-retrieval plan, and a PCC plan adds an envelope minimized from the passages, at most 12,000 characters (`AgenticOrchestrator+ReasoningChain.swift:1262-1270`, `AgenticOrchestrator+Maximum.swift:1450`, `RAGService+Agentic.swift:263-290`).
- **2026-12-24, Verifying phase, Expert.** - **Expert:** `VerificationGateService` after synthesis or refinement; can trigger repair or abstention. **Corrected 2026-10-20:** on Deep Think and Maximum answers the gates do not run in the shipped 5.6. From 5.7 they run once after the loop and set the label only, Verified when all nine pass with Gate A's floor raised by the mode: no repair, no abstention (`RAGService+AgenticQuery.swift:801-825`, `RAGService+Generation.swift:979-1027`, `ConfidencePolicyService.swift:26-46`).
- **2026-12-24, the five-year-old's version.** the librarian pulls one big pile of cards, once. She reads
- **2026-12-24, the conversation memory entry.** roughly 5, 10 or 20 turns by mode, older ones summarized.
