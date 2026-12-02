---
name: notion-roadmap
description: Read or update the OpenIntelligence roadmap in Notion, which is the source of truth for plans rather than Docs/ROADMAP.md. Use whenever the user asks what is planned, what is in progress, what the backlog or priorities are, or mentions the roadmap; and whenever a task starts or finishes work that a roadmap row tracks. Also use before answering any "what's next" or "is X on the roadmap" question, because answering those from memory has produced wrong answers.
---

# Notion roadmap

The Notion database is authoritative for plans. `Docs/ROADMAP.md` was a mirror and was the stale side
more than once; since 2026-09-29 it is a pointer here with a short dated status, and its old body is in
`Docs/Archive/ROADMAP_record_through_2026-09-29.md`. Never answer a roadmap question from memory or
from the markdown.

`.agents/workflows/sync-notion.md` describes the same job for Antigravity. Claude Code does not load
`.agents/`, which is why this skill exists. If the two disagree, whichever was verified more recently
wins, and fix the other in the same task.

## Identifiers, hardcoded on purpose

```text
database    37f49a74-d54f-81b7-9424-dae1288c0043
datasource  collection://37f49a74-d54f-81b0-92d9-000bce5e05fa
```

The two share their first two segments and differ in the last three. Query tools take the **data source** URL; `notion-fetch`
takes either.

**Never locate this database by workspace search.** Other databases in the workspace have
similar-looking rows and have already produced a wrong answer once. Theirs use emoji statuses
(`🔨 In Progress`); this one does not. If a result set contains an emoji status, you are reading the
wrong database. Discard it and say so.

## Reading

This server's `notion-query-data-sources` runs **SQLite against the data source URL as a table
name**. It does not take Notion filter objects.

```sql
SELECT url, "Name", "Status", "Component", "Priority", "Target Release",
       "date:Added:start" AS added, "date:Completed:start" AS completed
FROM "collection://37f49a74-d54f-81b0-92d9-000bce5e05fa"
WHERE "Status" != 'Completed'
ORDER BY "Status", "Name"
```

Pass it as `{"data": {"data_source_urls": ["collection://37f49a74-d54f-81b0-92d9-000bce5e05fa"], "query": "..."}}`.
Use `params` with `?` placeholders rather than interpolating strings.

Date properties are not queryable under their display name. Use the split columns
`date:Added:start`, `date:Completed:start`. Run `notion-fetch` on the database first if you need the
schema; it returns the full `CREATE TABLE` definition.

## Release scope is frozen; triage before you file

`CLAUDE.md` governs this and the rule is not advisory. **A new row defaults to `Future Backlog`.**
It gets the active release only if it passes one of three tests, and the row must name which:

1. **Data loss or corruption.** The user loses work, or the app silently damages what it stored.
2. **An advertised capability does not work.** Something the App Store listing, onboarding, Settings
   or the README claims, which does not do what it says.
3. **It blocks shipping.** The build cannot go out, or cannot go out honestly, until this is done.

Performance, retrieval quality, refactors, features, tooling and test coverage do **not** qualify,
however valuable. They are real work and they belong on the board — in `Future Backlog`, where they
do not inflate a release that is trying to close.

If a row is genuinely ambiguous, file it `Future Backlog` and say in the body why it might belong in
the release. Pulling a row forward is one property change; discovering three months later that the
release never converged because everything was tagged into it is not recoverable.

**State the closing condition in the body when you file.** "Closes when X is observed on device" is
the difference between a row that can end and a row that accumulates commentary. A row nobody can
close is a row that will still be open at the next release.

## Writing

**Starting** work a row tracks: set `Status` to `In Progress`.
**Finishing** it: set `Status` to `Completed` **and** `date:Completed:start` to today, **and set
`Shipped On` to the platforms where the change is actually installable**.

`Status` tracks the work; `Shipped On` tracks reach. A verified fix live on one platform is
`Completed` with `Shipped On: macOS`, not held open because iOS has not had a release. Decided
2026-08-28, and it is the reason the property exists: before it, such a row had no honest state.
**No row exists** for durable work: create one.

Update with `notion-update-page`, `command: "update_properties"`. Create with
`notion-create-pages` and `parent: {"type": "data_source_id", "data_source_id": "37f49a74-d54f-81b0-92d9-000bce5e05fa"}`.
Put the detail in the page `content` as Notion-flavored Markdown; keep the title short.

Pure docs-only or refactor-only changes need no row unless they close one.

## Schema, verified 2026-10-07 off the live data source

Never invent an option. These are the complete lists.

| Property | Options |
|---|---|
| `Status` | `To Do`, `In Progress`, `Completed`. There is no "Shipped". |
| `Component` | `Ingestion`, `Chunking`, `Indexing`, `Retrieval`, `Orchestration`, `Shortcuts`, `General`, `UI`, `Infrastructure` |
| `Priority` | `High`, `Medium`, `Low` |
| `Target Release` | `v4.0`, `v4.1`, `v4.2`, `v4.3`, `v4.3.1`, `v4.4`, `v4.5 (Phase 2B)`, `v4.6`, `v4.7 (iOS) / v3.0 (macOS)`, `v4.8 (iOS)`, `v4.9`, `v5.0`, `v5.0.1`, `v5.0.2`, `v5.1`, `v5.2`, `v5.3`, `v5.4`, `v5.5`, `v5.6`, `v5.7`, `v5.8`, `v5.9`, `Future Backlog`. `v5.9` holds 12 rows (read 2026-12-02); the data source's schema listing returns only the first options, so read a row's value rather than the listing to confirm an option exists. `v5.8` was added 2026-10-26 the same way (every option restated by name and colour; each kept its id), when 5.7 had shipped and the owner said 5.7 is where he stops for a while: the 27 `To Do` rows and the 6 `In Progress` rows whose work is not in the 5.7 build moved to it, and the rows whose work is in build 487 stayed on `v5.7` with `Shipped On` set (`In Progress` where they wait on a check on his phone or Mac). `v5.6` was added 2026-10-07 the same way as `v5.5` (every existing option restated by name and colour; the count of rows per release was read before and after and matched for all 20 options, 296 rows), and the eleven rows that 5.6's fixes track moved to it as `In Progress`. `v5.5` holds three rows as of that read. `v5.5` was added 2026-09-23 with `ALTER COLUMN "Target Release" SET SELECT(...)` restating every existing option by name and colour; the existing options kept their ids and all 262 rows kept their values (counts per release checked before and after). It has no rows: the three filed against it moved to `v5.4` the same day, when the owner put every change since 5.3 in 5.4, because App Store Connect has no 5.5. A new option cannot be created by writing it onto a row: the API refuses the value. |
| `Shipped On` | Multi-select: `iOS`, `macOS`. Added 2026-08-28. Empty means not recorded, **not** "not shipped". |
| `Target OS` | `All (26.5 & 27)`, `iOS/macOS 26.5 Only`, `iOS/macOS 27+ Only`. Optional; leave unset rather than asserting one for dev tooling. |
| Dates | `Added`, `Completed`, ISO dates, set through `date:<name>:start` |

## `Shipped On`, and why a single `Target Release` was not enough

The platforms diverged on 2026-08-26, when macOS reached 5.0.2 while iOS stayed on 5.0, so macOS
carried fixes iOS had not received. They re-converged with 5.2 on 2026-09-10 and have shipped together since; both are on 5.8
(since 2026-11-21, `Docs/SHIPPED_VERSION.json`), but they can diverge again. Before this property existed a row for
such a fix had no honest state — `Completed` lied to an iPhone user, `In Progress` lied to a Mac
user — and two rows silently drifted for exactly that reason.

Set `Shipped On` to the platforms where users can actually install the fix, which is not the same as
where it was written. `Target Release` stays the version it landed in; `Shipped On` is where that
version is live. A row can legitimately read `Target Release: v5.0.1`, `Shipped On: macOS`.

`v5.0.1` and `v5.0.2` were added 2026-08-28 for the same reason: both are real macOS releases, and
without them a macOS point-release fix had to be filed against `v5.0` or `Future Backlog`, neither
of which is true.

The two split-numbered `Target Release` options are historical. From 4.9 onward both platforms share
one version, so new rows use a single label such as `v5.1` and never a split one.

This table is a cache and has been the stale side before: it stopped at `v5.0` while `v5.1` had
already been added to the live database, which is how a session ends up filing new work against a
released version. Re-read the live data source with `notion-fetch` on the data source URL whenever
the active release changes, and re-date the heading above when you do.

## Getting `Target Release` right

Take it from the preflight's `active_release`:

```bash
python3 .codex/skills/route-openintelligence-work/scripts/repoos_router.py preflight --task "..."
```

Read `state`, not just `version`. `in_development` means the target is the next release and
`last_shipped` is already out; writing `last_shipped` onto new work is the error that got a build
rejected by App Store Connect on 2026-07-28. If it reports `unreleased` or
`unassigned`, the next version has not been named: stop and ask rather than picking the closest
option.

## Row titles are published

This database is the source for the public roadmap page, so a row title is public writing. Two
consequences:

- A title carrying an unmeasured figure publishes that figure. Describe the mechanism instead.
- Correct a wrong historical row in place with a dated note rather than deleting it, so the record
  shows what was claimed and when it was withdrawn. Use the `oi-claim-audit` skill before removing
  any specific technical name, figure, or capability from a row.

Blunt defect titles are the established voice here and are fine. Read a few existing rows before
writing one.

## Finish by reporting the exact rows you touched, with their URLs.
