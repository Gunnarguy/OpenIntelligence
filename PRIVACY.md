# OpenIntelligence privacy

The privacy policy is at **https://gunndamental.com/openintelligence/privacy/**. It's the one the App Store
listing links to, and from 5.7 the same text is in the app, in Settings, About, Privacy Policy. How the app decides
where an answer is written, and what can leave the device, is documented against the code in [Docs/PRIVACY_AND_ROUTING.md](Docs/PRIVACY_AND_ROUTING.md).

In short:

- Reading, indexing, searching and ranking your documents happen on your device.
- On iOS, iPadOS and macOS 27, Apple's Private Cloud Compute can write the final answer when every
  capability and consent check passes. With Hybrid in the model picker, that is an answer whose passages don't fit
  in the on-device model, and a Deep Think or Maximum answer drawn from more than one document. With Private
  Cloud Compute chosen, that is every answer drawn from your documents when it can be used, and Deep Think and Maximum can also send their intermediate reasoning
  passes there, each behind the same consent check. With On-Device chosen, a question you type in Chat is
  answered on the device, and on iOS and macOS 26 every answer is. Settings, Model & Privacy, Private Cloud Compute
  decides whether the app asks first: Never use,
  Ask when needed, or Allow without asking. To keep every answer on the device, set it to Never use. Everything else
  that writes an answer, such as Go Deeper and questions asked through Siri or Shortcuts, follows this permission. (Before 5.7 the last one was shown as "Allow for Deep Think and Maximum",
  though it was never limited to those modes.)
- What Private Cloud Compute gets is your question with recent conversation, the passages chosen as evidence with their
  document names and page numbers, the text read from a picture when you ask about one or search with one from
  Shortcuts, and the app's instructions to the model.
- Library sync through your iCloud Drive is available on Pro and Lifetime, and only when you turn it on.
- From 5.7 the app downloads a web page when you give it the
  address, with "Save a Web Page", the Link field of "Add to Library", a web address you paste on the
  Documents screen or a page you share to OpenIntelligence from another app's share sheet. The request goes to that
  site and carries nothing from your library.
- From 5.7, when a library is written in French, German, Italian, Portuguese, Spanish, Turkish or Chinese and your
  device doesn't have that language's word classes yet, the Atlas asks the device's system to load them, which it may
  download, so its labels leave out words such as "gently". The request carries the language and nothing from your
  library.
- From 5.7, the first time you dictate in a language your device has no speech model for, the system downloads
  Apple's. Your speech is recognized on the device.
- When you use Illustrate or Translate on an answer, the app opens Apple's own Image Playground or Translate sheet with
  text from that answer. Apple handles that text under its own privacy policy, and may process some of it on its
  servers.
- When you open the plans screen, and then not again for a day once it has an answer, the app asks Apple's public App
  Store lookup for its own rating. The request names the app and carries nothing about you or your documents.
- From 5.7, a question you ask with Siri or Shortcuts that would use Private Cloud Compute brings the app
  forward to ask first, with the same consent screen as the chat, unless you've already said yes or no;
  if the app can't come forward, the question is answered on the device.
- From 5.7 on iOS and macOS 27, when the app closes unexpectedly it can offer to email a crash report. The
  report holds the app and system versions, the device model and the part of the app's code that was
  running, and none of your documents, questions or answers. It leaves the device only if you send it, or share it
  from Settings, About.
- From 5.8, deleting a library also deletes its conversation memory (the library's recent questions and answers
  that a follow-up question can use). In earlier versions it stayed on the device.
- Delete a library's conversations before the library itself, because they aren't deleted with it. For a library set to
  iCloud Sync, deleting a document or the library also deletes its files and passages from your iCloud, and deleting a
  conversation deletes it there too.
- A list of words learned from your documents, which can include names and phone numbers, stays on the device after
  they're deleted.
- On iPhone and iPad, deleting the app deletes what it kept on that device, and the copy in your iCloud stays. On a Mac,
  delete your conversations, documents and libraries in the app first, because moving the app to the Trash can leave its
  files behind.
- From 5.9, a question about documents you name (Ask About a Document, or Siri and Shortcuts on named documents)
  neither reads nor adds to the conversation memory, and goes to Private Cloud Compute without earlier conversation.
- The app contains no third-party analytics, advertising or tracking code. Its only package dependency is
  swift-tokenizers.

`[evidence_level: artifact_derived, confidence: high, evidence_source: first line: the opening of Docs/PRIVACY_AND_ROUTING.md and Docs/ai/ARCHITECTURE.md]`
`[evidence_level: code_verified, confidence: exact, evidence_source: second line: FoundationModelSessionFactory.swift:86-110 (PCC only on 27); ModelExecutionPlanner.swift:78-90 (the Hybrid cases: `!localBudget.fits` and `complexityRequestsPCC`, corrected 2026-10-15); RAGService+Agentic.swift:214 (`budgetPin`: a PCC choice lifts the reasoning passes' on-device pin; line corrected 2026-10-14); RAGService+StandardRetrieval.swift:873-1018 (the consent check). Third line: WorkspaceSyncService+Bootstrap.swift:60-62. Fourth line: Package.resolved has one pin, swift-tokenizers; no AdServices, AdSupport, AppTrackingTransparency or analytics SDK import under OpenIntelligence/, searched 2026-09-29. The web page line, added 2026-10-12: WebPageFetchService.swift, and Docs/PRIVACY_AND_ROUTING.md, "A web page the person asks for is downloaded"]`
`[evidence_level: test_verified, confidence: high, evidence_source: the 5.8 and 5.9 lines, added 2026-11-24: ConversationMemoryService.removeMemory (5.8); ConversationContextRules.usesConversation, RAGService+QueryAnswer.buildGenerationPrompt and RAGService+AnswerFinishing (5.9), EarlierTurnsAndNamedValuesTests]`
`[evidence_level: code_verified, confidence: high, evidence_source: the lines added 2026-12-24, read at v5.9.0: RAGService+QueryPipeline.swift (reQueryWithAgenticMode) and SettingsStore.swift (what Never use sets); VisualIntelligenceIntents.swift (picture text); ImagePlaygroundService.swift (imagePlaygroundSheet) and ChatScreen+Body.swift (translationPresentation); AppStoreRatingSnapshot.swift; EvidenceThreadStore.deleteThread, WorkspaceSyncService+Bootstrap.deleteSharedLibrary and WorkspaceSyncService+Reconciliation.cleanupSharedWorkspace; ContainerVocabularyService.swift; OpenIntelligence.entitlements (the Mac app is sandboxed). What a deleted app leaves behind is Apple's documented behavior: support.apple.com/guide/iphone/remove-or-delete-apps-iph248b543ca/ios and support.apple.com/guide/mac-help/mh36833/mac, read 2026-12-24]`

## Corrections

- **2026-09-29.** The summary this file carried until 2026-09-29 made statements the code contradicts, among them that
  Private Cloud Compute ran as a local simulation. It is kept as a record at
  `Docs/Archive/PRIVACY_summary_2026-02.md`.
