# Rule: RepoOS Routing (always on)

You are inside the OpenIntelligence repository. It has a governance layer called RepoOS. You MUST route every task through it, with no exceptions and without waiting to be asked.

## On every session start
1. Read `Docs/ai/STATE.md` (current objective, what is verified, the next action).
2. `Docs/CANONICAL_OPENINTELLIGENCE_SOURCE_OF_TRUTH.md` supersedes every other doc: if any other doc contradicts it, that doc is stale. Read the section a task touches, not the whole file (AGENTS.md rule 15).
3. Evidence Threads Phases 1A to 1D are COMPLETE: never re-implement them. `Docs/AppleIntelligenceTransitionPlan.md` is that phase history, not a startup read.
4. Read large documents by section (`grep -n '^## ' <file>`, then that range), never whole. `CHANGELOG.md` above all: only its first numbered section is the open release.

## On every task
1. Read `.codex/skills/route-openintelligence-work/SKILL.md` and run its `repoos_router.py preflight` command with the user's request and known paths. Record its active release and exact changelog/release-notes targets.
2. The preflight matches the task to a row in `Docs/AuditArtifacts/RepoOS/change_impact_matrix.csv` and prints it. Read `Docs/RepoOS/00_REPO_COMMAND_CENTER.md` only when no row matches or the task changes routing.
3. That row is binding: read the `read_first_docs` (only the named section where one is named), stay inside `allowed_edit_paths`, never touch `forbidden_edit_paths`, run `required_tests`, and update `required_docs_to_update` in the SAME task, not later and not when asked.
4. Evaluate Notion relevance on every task. Sync the roadmap at start and verified completion when required by the workspace skill and `.agents/rules/01-docs-and-notion-sync.md`.
5. If no row matches, use `Docs/RepoOS/01_TASK_ROUTER.md` route 13 rules (treat as config-risk: stop and ask).

## Hard boundaries (from Docs/RepoOS/03_FORBIDDEN_EDIT_BOUNDARIES.md)
Never edit without the user naming the file in their approval: `project.pbxproj`, `*.storekit`, `*.entitlements`, `Info.plist` capabilities, `Package.swift` dependency pins, `ChatMessage.swift`, `WorkspaceSyncService.swift` and its `WorkspaceSyncService+*.swift` files, `SQLiteFullTextService.swift` schema, `BNNSVectorDatabase.swift` format, `EntitlementStore.swift`, `QuotaPolicy.swift` tier limits, `RAGAppIntents.swift` shortcut count (10 of 10 slots used: adding one means removing one), `FoundationModelRoutePolicy.swift`, `FoundationModelSessionFactory.swift`, `EngineSDKCompatibility.swift`.

## Stop conditions
- Present an implementation plan and WAIT for `PROCEED: IMPLEMENT` before the first source edit.
- Stop and ask if a fix would require touching a hard-boundary file.
- Never run destructive git commands. Never delete docs. Never `git add .`
