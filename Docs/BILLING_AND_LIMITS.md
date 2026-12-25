# Billing and Limits

The plans OpenIntelligence 5.9 sells, what each one allows, how the app keeps earlier purchases, and how prices and sales are set. The limits come from `QuotaPolicy.swift` and the product identifiers from `BillingProduct.swift`, both checked on 2026-12-24. "From 5.9.1" marks what the next version does differently. Where this page and the code disagree, the code is right.

## 1. Product Identifier Register

The StoreKit product identifiers are in [BillingProduct.swift](../OpenIntelligence/Services/Billing/BillingProduct.swift):

| Product Identifier | rawValue | Kind | Associated Tier | Description |
|---|---|---|---|---|
| Pro Monthly | `"pro_monthly"` | Subscription | Pro | Pro, billed each month. |
| Pro Annual | `"pro_annual"` | Subscription | Pro | Pro, billed each year. |
| Lifetime (reference name Lifetime Cohort) | `"lifetime_cohort"` | Non-Consumable | Lifetime | One payment, for good. The name shown has been "Lifetime" since 5.5 (2026-09-29), and the identifier didn't change. |
| Document Pack Add-On | `"doc_pack_addon"` | Consumable | None | **No longer sold.** Each pack gave 10 more documents, and the app still counts packs people already own. Section 3 has the rules. |

---

## 2. Resource Quotas & Limits

The limits are in [QuotaPolicy.swift](../OpenIntelligence/Services/Infrastructure/Configuration/QuotaPolicy.swift) and [EntitlementStore.swift](../OpenIntelligence/Services/Billing/EntitlementStore.swift) checks them before a document is imported or a library is made.

### Quota Matrix by Tier

| Feature / Resource | Free Tier | Pro Tier | Lifetime Tier |
|---|---|---|---|
| **Document Limit** | 5 documents | 1,000 documents | Unlimited |
| **Library Limit** | 1 library | 10 libraries | 20 libraries |
| **Conversations in each library** | 5 | 20 | Unlimited |
| **Maximum Mode Runs** (from 5.9.1, Go Deeper in Maximum counts too) | 3 per day | Unlimited | Unlimited |
| **Standard Mode Runs** | Unlimited | Unlimited | Unlimited |
| **Deep Think Runs** | Unlimited | Unlimited | Unlimited |
| **Private Cloud Compute** | Yes, on iOS, iPadOS and macOS 27, after you agree | Same | Same |
| **iCloud Sync** | No | Yes | Yes |
| **Watched folders, adding one** | No | Yes | Yes |
| **Watched folders, stopping one** | Yes | Yes | Yes |

The numbers are the ones in `QuotaPolicy.swift`. The Maximum row comes from `EntitlementStore.swift`, which gives Free `.meteredDaily(QuotaPolicy.freeMaximumModeDailyLimit)` and every other plan `.unlimited`. Pro holds 1,000 documents in 10 libraries. Only Lifetime has unlimited documents, in up to 20 libraries. The three Maximum runs a day on Free have been counted since 5.4: from 2026-05-12 until then the limit was shown and never enforced. `[evidence_level: code_verified, confidence: exact, evidence_source: QuotaPolicy.swift freeDocumentLimit=5, proDocumentLimit=1_000, lifetimeDocumentLimit=.max, freeLibraryLimit=1, proLibraryLimit=10, lifetimeLibraryLimit=20, freeEvidenceThreadLimit=5, proEvidenceThreadLimit=20, freeMaximumModeDailyLimit=3; EntitlementStore.buildSnapshot; read 2026-12-24]`

### What the limits count

The document limit counts the person's own documents and the library limit their own libraries
(`RAGService.countedDocumentCount`, `ContainerService.countedLibraryCount`). Neither counts the **guide library**
(`ContainerService.ensureGuideLibrary`, "OpenIntelligence Guide", on the device only), where the app's three guides are
imported, nor the guides themselves wherever an earlier version imported them (`SampleDocumentManager.isGuide`).
Through 5.7 the guides went into General and counted, so a free plan had two documents left. Anything the person adds
while the guide library is open goes to the first library of their own, which is opened. A deleted document frees its
place. I decided that on 2026-11-03, because a count that never went down would be a worse start than people swapping
their five documents around.
`[evidence_level: test_verified (GuideLibraryTests), confidence: high]`

The conversation limit counts a library's conversations (`RAGService.countedThreadCount`), and the plans screen's
"Chats here" shows the same count. It leaves out one: the library's chat from before 4.4, which 4.4 to 5.9 did not show
and 5.9.1 brings back, so it takes no place from the person (2026-12-24).
`[evidence_level: code_verified, confidence: high]`

### What counts as a Maximum run

The limit is the same as before, three a day on Free. What changed for 5.9.1 is when a run is counted.

- **From 5.9.1** a run is counted once its answer is back, and only when Apple's model wrote something in it
  (`QuotaPolicy.countsAsMaximumRun`). A question, a Retry and a Go Deeper asked with Maximum selected all count.
- **These aren't counted:** a run that failed or was stopped, a run the app finished as a Standard answer, an answer
  copied from a document with no model, an answer made of excerpts because the model couldn't run, and a question asked
  of a library with nothing in it. A run that searched and found nothing is counted, because the model planned its
  searches.
- **It counts for the day the question was asked**, in Chat and from Siri or Shortcuts. An answer that comes back after
  midnight takes nothing from the new day. The app keeps one day and one count, so any change of day starts at zero.
  Changing the device's date by hand gives extra runs, and that's accepted: refusing them could leave someone whose clock
  was wrong without runs once it's right (`MaximumModeQuotaStore`).
- **Through 5.9** a run was counted when the question was sent, so one that failed or was stopped cost one of the three.
  Go Deeper with Maximum selected cost none.
- With the three used, the app says so before it starts another, and offers the other modes and the plans
  (`ChatScreen.canAskInSelectedMode`). A Retry stopped this way keeps the question and its answer on screen from 5.9.1.
  Through 5.9 it removed both.

`[evidence_level: code_verified, confidence: high, evidence_source: QuotaPolicy.swift countsAsMaximumRun; ChatScreen+Sending.swift canAskInSelectedMode and countMaximumRun; ChatScreen+Actions.swift goDeeper; 5.9's ChatScreen+Sending.swift:213-217; read 2026-12-25]`

### What the app says at a limit (from 5.9.1)

- **Libraries, on Lifetime.** At 20 libraries a message says "You Have 20 Libraries" and "That's the most any plan has.
  Delete one to make room for another." The other plans see the plans screen, because a bigger plan exists.
- **Conversations.** The alert is titled "Conversation Limit Reached" and gives the plan's limit for a library. The list
  itself is still headed "Evidence Threads", which I decided to keep (`Docs/ai/DESIGN.md`).

`[evidence_level: code_verified, confidence: high, evidence_source: presentLibraryLimit; ThreadSidebarView.swift:148; MacShell.swift:280; read 2026-12-25]`

### What each plan advertises, and the rule behind it

Rewritten 2026-09-18, because the bullets on the plans screen sold storage ("up to 1,000 documents",
"10 libraries", "expanded workspace limits") and said nothing about the model. That was decided from
the app's own sales records, which aren't in this repository.

The rule: **a plan bullet may name only what that plan gates.** Deep Think and Private Cloud Compute
are in the free plan (the table above), so they can't be listed as Pro benefits. The one model
feature a paid plan changes is Maximum mode, which has `QuotaPolicy.freeMaximumModeDailyLimit` runs
a day on Free and no cap on Pro and Lifetime, so it's the first bullet of every paid plan. The
document and library limits come after it. A tagline never has a price typed into it, because each
storefront has its own and `displayPrice` is the source.

`[evidence_level: code_verified, confidence: exact, evidence_source: PlanUpgradeSheet.swift planOptions; PlanBenefits.swift; QuotaPolicy.swift; EntitlementStore.swift maximumModePolicy]`

### What the plans screen lists

The bullets and the comparison table are in `PlanBenefits.swift`, built from `QuotaPolicy`, and `PlanBenefitsTests`
holds them to the rule above. Watched folders are listed, because a paid plan gates them. A plan that lapses stops the
checks, and everything already imported stays. iCloud Sync is gated too (`hasICloudSyncAccess` in
`ContainerSettingsSheet.swift`), and I've left it off the screen on purpose. Roadmap row
`3ca49a74d54f8103b69be921f0335171` records real data loss from sync. It closes only when an iPhone and a Mac use one
library through a session and the count of conflict copies doesn't grow. My phone had 519 of them on 2026-11-02. Until
that check passes the app doesn't advertise sync any harder, and `testICloudSyncWaitsForTheTwoDeviceCheck` fails on the
day the bullet is added, as a reminder.

**When a plan ends (from 5.9.1).** The libraries that synced stop syncing and are marked Local Only on each device. Their
copies stay on the device and in iCloud, and they sync again by themselves when the plan is back. Sync stops at once only
for a refund of the newest purchase, when the account has no other that is still good. For anything else, a subscription that ran out
included, it stops when the App Store shows no plan in two launches on that device. Through 5.9 one empty answer
switched every library to Local Only, and a plan that came back left them that way. Limits, prices and what each plan
includes are the same as in 5.9. `[evidence_level: code_verified, confidence: high, evidence_source: WorkspaceSyncService+PausedLibraries.swift, EntitlementStore.swift planEndIsProven; tests in Night591SyncPlanTests and Night591SyncStepsTests; not seen with a real lapse]`

`[evidence_level: code_verified, confidence: exact, evidence_source: PlanBenefits.swift; phone trace 2026-11-01 11:16]`

**How it opens.** The Plan & Usage row in Settings and the Plan block of the panel at the top of Settings both open the
screen in one tap. The limits, Maximum running out, watched folders, the sale banner and onboarding open it too, each
with its own `PlanUpgradeEntryPoint`. On a Mac a Settings page replaces the list, so each page presents the sheet itself
(`detailScroll` in `SettingsView+List.swift`). `[evidence_level: measured, macOS 27 and iOS 27 Simulator screenshots]`

**What's on it, in order.**

From 5.9.1 a notice comes first on a device where Apple's model can't run (`PlanDeviceNotice`). It says why (the device
isn't eligible, Apple Intelligence is off, the model is still downloading, or it isn't available right now), that
questions come back as excerpts, and that Deep Think and Maximum can't run on any plan. On a device that will never run
them it also says what a paid plan does add there: room for more documents, libraries and conversations, and watched
folders. Through 5.9 the screen offered Maximum with no daily cap on such a device and said nothing. The line under the
table now reads "Apple Intelligence, Deep Think and Private Cloud Compute are in every plan, on devices that can run
them." `[evidence_level: code_verified, confidence: high, evidence_source: PlanBenefits.swift PlanDeviceNotice and inEveryPlan; PlanUpgradeSheet.swift deviceNotice; read 2026-12-25]`

1. The reason it opened, unless that was Settings.
2. The "Your plan" panel: documents, libraries, conversations in the open library and Maximum left today when it's
   opened from Settings, and the plan's limits from anywhere else. Under it is the line "App Store privacy label: Data
   Not Collected".
3. One line about a sale, when `LaunchSale` confirms one.
4. The three plan cards: Pro (Annual), Pro (Monthly), then Lifetime, each with its live price, its bullets and its
   button. Annual's is the filled one.
5. The "Free, Pro and Lifetime" table: one row for each thing a paid plan changes, with your own plan marked "(yours)".
   The rows are Maximum mode, documents, libraries, conversations in each library and watched folders
   (`PlanBenefits.comparison`). `testTheComparisonListsEveryPaidGate` holds them to `QuotaPolicy`.
6. Links to restore purchases, manage the subscription and redeem a code, the store rating, the renewal terms, and the
   EULA and privacy links.

The app plays one success haptic after a purchase that returns a transaction, or a restore that leaves a paid plan. I
haven't felt it, because the Simulator plays none and no purchase was made for the check. `[evidence_level:
code_verified, confidence: high, evidence_source: PlanUpgradeSheet.swift; PlanBenefits.swift; order and privacy line
measured in iOS 27 Simulator screenshots, 2026-11-15]`

### What each plan says against the others

Since 5.5 each card compares itself with the others in the customer's own currency, from StoreKit's
live prices. It says nothing until both products it compares have loaded in one currency, and the
US fallback prices are never used for a comparison.

| Card | Label beside the name | Under the price |
|---|---|---|
| Pro (Monthly) | Month to month | nothing, because the others are compared with it |
| Pro (Annual) | none | "Save N% vs Monthly", N rounded down (58 at $4.99 and $24.99, 57 in Mexico), and "$X a month, billed yearly", rounded up in the currency's smallest unit ($2.09, ¥334) |
| Lifetime | Pay once | "Less than a year of Monthly" when its price is below twelve Monthly payments, and "Pays for itself against Pro Annual in N months" |

Every figure the app works out is below the billed price and smaller than it. Apple: "the amount that will
be billed must be the most prominent pricing element in the layout", and a per-month breakdown or a
saving against another plan "should be displayed in a subordinate position and size to the annual
price". The arithmetic is `PlanPriceComparison`, pinned by `PlanPriceComparisonTests`.

Win-back offers aren't shown on this screen. I decided that on 2026-09-29, because StoreKit already
shows its own win-back sheet in the iPhone and iPad app when the App Store sends a win-back message
(`Message` isn't available on macOS), and the offers can be redeemed in the App Store and in
Subscription settings on every platform.
`[evidence_level: code_verified, confidence: exact, evidence_source: PlanUpgradeSheet.swift dealBadge(for:), comparisons(for:), livePrices; PlanPriceComparison.swift; https://developer.apple.com/app-store/subscriptions/ "Billing amount" and https://developer.apple.com/documentation/storekit/supporting-win-back-offers-in-your-app, both fetched 2026-09-29; StoreKit.swiftinterface in the macOS 27 SDK, Message marked unavailable on macOS]`

### Readable at every text size

On 2026-10-16, for 5.7, I went through this screen with Apple's accessibility audit and with screenshots in light and dark
at the default and the largest text sizes. The gray subheading was too faint at 3.48 to 1 and is now 5.23 to 1
(`DSColors.secondaryText`), and gray words on a purple tint, at 3.34 to 1, took the label color. At accessibility sizes
the title is inline, because the large one was cut to "Workspace...". The screen's layout has changed since.
`[evidence_level: measured (iOS 27.0 Simulator, BenchmarkRuns/2026-10-16-accessibility-pass-3/), confidence: high, evidence_source: PlanUpgradeSheet.swift as it was in 5.7]`

---

## 3. Document Pack Add-On Mechanics (discontinued product, retained for existing owners)

The pack was withdrawn from sale in 4.4, so nobody can buy one now. This is how the app still honors packs bought before then. The product isn't in `StoreKitConfiguration.storekit` and has no place on the plans screen. `StoreKitBillingService` still asks for it through `BillingProduct.allCases`, and StoreKit leaves it out of the answer. `[evidence_level: code_verified, confidence: exact, evidence_source: StoreKitConfiguration.storekit, BillingProduct.swift, PlanUpgradeSheet.swift, StoreKitBillingService.swift:42]`

- **Allowance:** each `"doc_pack_addon"` transaction adds an entry worth 10 documents to `documentPacks`.
- **Cap:** at most **3 packs** count at once, so 30 more documents (`hasReachedDocumentPackCap` in [EntitlementStore.swift](../OpenIntelligence/Services/Billing/EntitlementStore.swift#L48)).
- **Expiry:** a pack whose date has passed is removed when the app starts (`pruneExpiredDocumentPacksIfNeeded()`).

---

## 4. Entitlement Reconciliation & Legacy Protection

- **Earlier purchases keep Lifetime.** A protection saved on the device (`LegacyProtectionState`) gives the Lifetime plan whatever StoreKit says the current plan is. Two purchases earn it, through `EntitlementStore.protectionEarned(by:originalPurchaseDate:isRevoked:)`: a Lifetime purchase, and a Pro subscription that began before 2026-09-30 00:00 UTC (`subscriptionProtectionCutoff`). A subscription that began later gives Pro while it's active and nothing after, and a refunded purchase earns nothing. The check at launch, the scan of the purchase history on a new device, and each purchase or restore all use that one rule.
  - **Why the date:** through 5.4 every paid purchase earned the protection, a free trial included, so one month of Pro, or a trial that never became a payment, was Lifetime for good. On 2026-09-29 I decided that people who got it that way keep it (`Docs/ai/DECISIONS.md`, 2026-09-29). I haven't checked whether a subscription that lapses and is bought again keeps its first purchase date. Apple documents that `originalID` stays the same across renewals and restores.
  - **Also:** owners of the discontinued Document Pack (section 3) have Lifetime too, as `.legacyDocumentPackOwner`. Protection already saved on a device is never lowered, and a refund doesn't clear it (`handleRevocation`).
  `[evidence_level: code_verified, confidence: exact, evidence_source: EntitlementStore.swift:235-258 (the rule and the date), 402-470, 599, 620; MonetizationPolicy.swift:22-27; EntitlementProtectionTests (8 tests); Transaction.originalPurchaseDate in the Xcode 27 iOS StoreKit swiftinterface; developer.apple.com/documentation/storekit/transaction/originalid, read 2026-09-29]`
- **Screens show the plan with protection counted.** `effectiveTier` is that plan, and `activeTier` is only what StoreKit reports now. The plans screen and Settings read `effectiveTier`. They read `activeTier` only to say why the plan is Lifetime ("Grandfathered from prior purchase"). `[evidence_level: code_verified, confidence: high, evidence_source: PlanUpgradeSheet.swift; SettingsView.swift subscriptionStatusText]`
- **In Debug builds** the app can pretend a purchase was made (`simulateDebugPurchase(_:)`), on a device as well as in the Simulator. Release builds don't have it (`#if DEBUG` in `EntitlementStore.swift`).

---

## 5. Promotional pricing and the launch sale

### Where a sale is announced, and where it is not

A sale is announced in three places. The plans sheet and the `LaunchSaleBanner` at the top of Chat and Documents (on the
free plan) both read `LaunchSale.offer`, which returns nothing unless StoreKit's live price is below the recorded regular
price in the customer's currency and the date is inside the window. The third is the App Store promotional text. It's set
through the API on the live version, so it's the only one a person has to take down when the sale ends, and the metadata
history has the text to put back. There's no countdown, no "only N left" and no plan chosen in advance. The text gives the
real discount and the real last day. No sale is running in 5.9: the only window closed on 2026-09-30, and a new one needs
a new build.

The Lifetime card also gives its price in months of Pro Annual (`LaunchSale.monthsOfAnnual`), from StoreKit's live prices
for the customer's storefront, rounded down, and only once both products have loaded. At $49.99 against $24.99 that's 24
months.

### Regular prices, as App Store Connect holds them

Only the US price is set by hand. Apple works out the other 174 storefronts from it, and those are the prices customers
pay, so the ones below were read from the API and not converted. They're the prices scheduled on 2026-09-29: Lifetime
from 2026-09-30, and both Pro subscriptions from 2026-10-01.

| Currency | Lifetime | Pro Annual | Pro Monthly |
|---|---|---|---|
| USD | 49.99 | 24.99 | 4.99 |
| GBP | 49.99 | 24.99 | 4.99 |
| EUR (Germany) | 59.99 | 29.99 | 5.99 |
| CAD | 69.99 | 34.99 | 6.99 |
| AUD | 79.99 | 39.99 | 7.99 |
| INR | 4999 | 2499 | 499 |
| JPY | 8000 | 4000 | 800 |
| BRL | 299.90 | 149.90 | 29.90 |
| MXN | 999 | 499 | 99 |

Each change, and what it replaced:

- **Lifetime** went to $49.99 on 2026-09-30, the day the launch sale at $39.99 ended. It was $59.99 before the sale.
- **Pro Annual** went from $29.99 to $24.99 and **Pro Monthly** from $5.99 to $4.99 on 2026-10-01. Annual went down in 161
  storefronts and Monthly in 166, and none went up. People who already subscribed renew at the lower price.
- **Win-back offers:** $14.99 for the first year of Annual (`winback_annual_2026_1499`, 2026-10-01 to 2027-10-01), and
  $2.99 a month for three months of Monthly. An older $19.99 offer for Annual can't be ended through the API while it's
  live and stays until 2027-09-24. App Store Connect says that where offers overlap, "the best offer will be shown".
- The local `StoreKitConfiguration.storekit`, which only Xcode and the Simulator read, has the same three US prices and no
  introductory offer.

`[evidence_level: measured, confidence: exact, evidence_source: POST /v1/inAppPurchasePriceSchedules and GET .../manualPrices, 2026-09-29; GET /v1/subscriptions/{id}/prices per territory and /v1/subscriptions/6756638919/winBackOffers, read 2026-09-29 after the changes; StoreKitConfiguration.storekit]`

A currency doesn't always have one price. At the $49.99 point, USD is 49.99 in 87 territories and 59.99 in 22, and EUR is
59.99 in 24 and 49.99 in one, Montenegro. `LaunchSale` looks prices up by currency, so since 5.7 it also has a table of
those 23 territories (`regularLifetimePriceExceptions`), and it says nothing about USD or EUR until the storefront's
country is known. `scripts/verify_sale_prices.py` compares every territory's price with what the app would show there. Its
run on 2026-10-17 found 175 territories, 141 matching, 34 with no recorded price (so no banner there) and 0 that differ.
`[evidence_level: test_verified (LaunchSaleTests), confidence: high for the table, medium for the storefront read, which
no sale has exercised; evidence_source: LaunchSale.swift]`
`[evidence_level: measured, confidence: exact, evidence_source: open-ended rows of /v1/inAppPurchasePriceSchedules/6756638872/automaticPrices and manualPrices, 175 territories, grouped by /v1/territories currency, 2026-09-29]`

US proceeds are 85% of the list price under the Small Business Program, which the price point
records show directly.
`[evidence_level: measured, confidence: exact, evidence_source: proceeds field on USA price points (85%), 2026-09-09]`

### How a discount is delivered, and why the app has to announce it

A non-consumable can't have a "sale" in the App Store sense. The only mechanism is a
**temporary price change**, which App Store Connect accepts with a start and an end date and
reverts on its own. The longest it can run is one year.
`[evidence_level: documented, confidence: exact, evidence_source: https://developer.apple.com/help/app-store-connect/manage-in-app-purchases/schedule-price-changes-for-in-app-purchases, fetched 2026-09-09]`

**The App Store shows no strikethrough, no "was/now" and no sale badge for in-app purchases.** A
customer sees only the smaller number during a price change. Nobody knows it's a discount unless
the app says so, and that's what `LaunchSale` and the banner on the plans screen are for.

### What `LaunchSale` guarantees, and what it does not

`OpenIntelligence/Features/Billing/LaunchSale.swift` advertises nothing unless both hold:

1. `now` is inside `LaunchSale.window`.
2. StoreKit's reported price is strictly below the regular price recorded for Lifetime **in
   that customer's currency**.

With condition 2, the app says nothing if the price change was never scheduled, never reached a
storefront or has already ended, whatever the date is. The percentage comes from the two real
prices, rounded **down** so the saving is never overstated. It's worked out for each storefront,
because Apple rounds each territory to its own price point.

**The limit.** Condition 2 checks that the price is below a number built into the app. It can't check
that a sale is running. Apple changes its generated prices when tax and exchange rates move, so a
table recorded today can be wrong in six months, and the app would then advertise a discount nobody
scheduled. Run `scripts/verify_sale_prices.py` before every sale. `EntitlementStore` keeps its
products in memory, so `PlanUpgradeSheet` reads them again when it opens, and the banner and the
checkout show the same price.
`[evidence_level: code_verified, confidence: high, evidence_source: LaunchSale.swift offer(for:storeProduct:now:), PlanUpgradeSheet.swift .task, OpenIntelligenceTests/Features/Billing/LaunchSaleTests.swift]`

### Why only Lifetime is ever discounted

Pro Annual and Pro Monthly are never put on sale.

- **Pro Annual has no free trial since 2026-09-18.** I withdrew the 7-day trial that day. That
  was decided from the app's own sales records, which aren't in this repository. All 175 of its per-territory offers
  were deleted through `DELETE /v1/subscriptionIntroductoryOffers/{id}`, and listing them again returned none. It could take an introductory
  offer again. The next point is why it still doesn't take a sale.
- **A temporary price change on a subscription creates a price increase later.** When the price
  reverts, everyone who subscribed at the sale price faces an increase at renewal. Apple
  requires consent where a region demands it, where the increase exceeds 50% and about US$50 a
  year, or where the subscriber saw an increase in the last 12 months, and a subscriber who does
  not consent has the subscription expire at the end of the current cycle.

Lifetime is bought once, so when its price goes back up nothing changes for anyone who already bought it.
So only Lifetime is discounted. That was decided from the app's own sales records, which aren't in this repository.
`[evidence_level: documented+measured, confidence: exact, evidence_source: GET /v1/subscriptions/{id}/introductoryOffers, 0 rows for pro_annual and pro_monthly, 2026-09-29 (the trial was withdrawn 2026-09-18; the local StoreKitConfiguration.storekit carried it until 2026-09-29); https://developer.apple.com/help/app-store-connect/manage-subscriptions/manage-pricing-for-auto-renewable-subscriptions/ and .../set-up-introductory-offers-for-auto-renewable-subscriptions/, fetched 2026-09-09]`

### One US price change is a different discount in every storefront

Apple rounds each territory to its own set of prices, so a US change from $59.99 to $39.99 is 33% off only in the USA and
the UK. These are Apple's own prices for the $39.99 US price point, not conversions:

| Territory | Regular | Sale | Off |
|---|---|---|---|
| Mexico | MX$1299 | MX$899 | 30% |
| India | ₹5900 | ₹3999 | 32% |
| USA, United Kingdom | 59.99 | 39.99 | 33% |
| Germany | €69.99 | €44.99 | 35% |
| Canada | CA$79.99 | CA$49.99 | 37% |
| Brazil | R$399.90 | R$249.90 | 37% |
| Australia, Japan | A$99.99, ¥10000 | A$59.99, ¥6000 | 40% |

This is why `LaunchSale.percentOff` computes per storefront from the customer's own two prices
and doesn't show one figure everywhere. Text that has to be true in every country says "a third off" and gives no
percentage. The smallest discount across these nine is 30%.
`[evidence_level: measured, confidence: exact, evidence_source: /v1/inAppPurchasePricePoints/<USA 39.99>/equalizations, 174 rows, read 2026-09-09]`

### Writing the price change: the schedule is replaced, not amended

There's no call that adds one price change. `POST /v1/inAppPurchasePriceSchedules` replaces the **whole** schedule, and
the schedule has to cover all of time: the intervals can't overlap, there can't be a gap between them, and the last one
can't have an end date.

So a temporary sale is **three** intervals, because the regular price has to cover the time before
the sale and the time after it:

| Interval | Price | Role |
|---|---|---|
| `null` to start | 59.99 | open at the start of time |
| start to end | 39.99 | the sale |
| end to `null` | 59.99 | what it reverts to, open forever |

`[evidence_level: measured, confidence: exact, evidence_source: two HTTP 409 responses from POST /v1/inAppPurchasePriceSchedules, 2026-09-09. ENTITY_ERROR.INVALID_INTERVAL: "Adjacent intervals must not intersect for USA: [null - null] and [2026-09-15T00:00 - 2026-09-30T00:00]". ENTITY_ERROR.INVALID_END_DATE: "Entire timeline must be covered for USA. Rightmost interval must not have an end date". Apple's reference documents the field names but none of this.]`

For the check in `schedule_sale.py`, the regular price is the one in the interval with **no end date**. While a sale is
scheduled the first interval has the regular price too, and the last one is what customers pay once the sale ends.

The error messages also settle two things Apple's help pages don't say. Inline entity ids have to be written
`${local-id}`, with the braces. And an interval includes its start date and not its end date, because two intervals that
meet share that date without overlapping. So the end date is the day the price **goes back**, and the last day at the sale
price is the day before. `LaunchSale.deadlineText` names that day.
`[evidence_level: measured, confidence: high, evidence_source: same two 409 responses; the half-open reading is what makes "must not intersect" and "must be covered" simultaneously satisfiable for adjacent intervals sharing a date, and is confirmed by Apple accepting that shape]`

### Running a sale

1. `zsh -ic 'python3 scripts/verify_sale_prices.py'` and fix any drift it reports.
2. Set `LaunchSale.window` **before the build**, since it compiles into the binary:
   `scripts/schedule_sale.py --start ... --end ... --write-window`.
3. On release day, the same script with `--confirm` writes the temporary price change.

Don't skip step 1, because it's what keeps the struck-through price right. `schedule_sale.py`
reads the live schedule first. It refuses to write if the regular price isn't the one it expects, or if a price outside
the USA was set by hand, because in either case the new schedule would change or delete a real price without saying so.
The full procedure, with the exact figures of the first sale, is
`Docs/Release/5.2/launch-sale.md`.

### Offer codes, for targeted discounts that leave the list price alone

Offer codes cover consumables, non-consumables and non-renewing subscriptions as well as
auto-renewable ones, and promo codes for in-app purchases were retired on 2026-03-26. Limits: 10
active offers per app, up to 1,000,000 codes per app per quarter, one-time-use batches of 500 to
25,000, custom-code batches up to 25,000 redemptions, a maximum 6-month expiry, and one
redemption per customer per offer. An offer can be a lower price as well as free.
`[evidence_level: documented, confidence: exact, evidence_source: https://developer.apple.com/help/app-store-connect/manage-in-app-purchases/create-offer-codes-for-in-app-purchases/, fetched 2026-09-09]`

For a win-back or a small group I use offer codes and leave the price alone. They don't touch the
public price, and each redemption can be traced to its offer.

**Redeeming a code in the app.** Since 5.7 the plans sheet has a "Redeem a Code" button under Restore
Purchases. It presents Apple's redemption sheet: `offerCodeRedemption(options:isPresented:onCompletion:)`
on iOS 27 and macOS 27, whose result is the transaction the redemption produced, and the call it
replaces on iOS 26 and macOS 26, whose result only says the sheet was shown. Apple's page for the
call says a code is redeemed through that sheet and not through an interface of the app's own. A
redeemed transaction reaches the app through the `Transaction.updates` listener that purchases
already use. On 27, where the transaction is handed back, the sheet also reads the current
entitlements again two seconds later. On 26 it doesn't, because a closed sheet says nothing about a
redemption. That listener drops a product identifier outside `BillingProduct`, so a code has to be
for one of the app's own products. `[evidence_level: build_verified for the button and sheet, documented for Apple's behaviour; confidence: high; evidence_source: PlanUpgradeSheet.swift, RedeemCodeEntry.swift, RedeemCodeOutcomeTests; developer.apple.com/documentation/swiftui/view/offercoderedemption(options:ispresented:oncompletion:), fetched 2026-10-09; the StoreKit interface in the Xcode 27.0 SDK]`
No code has been redeemed with it, in the sandbox or anywhere else. `RedeemOption`, the type of the
new call's options, has no values in the Xcode 27.0 SDK, so the set passed is empty.

## 6. The privacy policy screen (`PrivacyPolicyView`, kept under Features/Billing)

The privacy policy inside the app has the same sections as gunndamental.com/openintelligence/privacy/.
`scripts/privacy_policy.py` writes both from one text, together with Gunzino's hand-written copy of the page, which its
deploy compares the built page with (`Docs/ai/RUNBOOK.md`, "Changing the privacy policy"). The Privacy Policy row in
Settings, About opens it. The plans screen links to the website's copy.

The text describes versions 5.8 and 5.9. It names the permission as "Settings, Model & Privacy, Private Cloud Compute",
with its three choices: Never use, Ask when needed, or Allow without asking. It says a question about named documents goes
to Private Cloud Compute without the earlier conversation, from 5.9 (`ConversationContextRules.usesConversation`), and
that deleting a library deletes its conversation memory, from 5.8 (`ContainerService.deleteContainer` calls
`ConversationMemoryService.removeMemory`). `[evidence_level: code_verified, confidence: high, evidence_source:
PrivacyPolicyView.swift]`

*2026-12-24:* `scripts/privacy_policy.py` had fallen behind the screen: a run would have put older words back in the app. It
now writes the same text as `PrivacyPolicyView.swift`: what a Spotlight entry holds, the speech model Apple downloads the
first time dictation is used (`VoiceDictation`, `AssetInventory.assetInstallationRequest`), and that the App Store rating is
read when the plans screen opens. The two copies in the Gunzino repository, one of them the website's page, keep the
older words until the script is run there and the site is published. `[evidence_level: code_verified, confidence: high]`

What the policy says, checked against the code on 2026-10-15:

- No advertising or tracking code: no `AdSupport`, `AppTrackingTransparency`, `SKAdNetwork` or `AdAttributionKit`
  in the app. `URLSession` is used by `WebPageFetchService` (an ephemeral session that never accepts or sets
  cookies) and by `AppStoreRatingSnapshot`. `LocalOpenAIServerLLMService.swift` is inside `#if false`.
- Private Cloud Compute is iOS, iPadOS and macOS 27 only: `FoundationModelSessionFactory` throws `modelUnavailable`
  before 27. Show Details on `CloudConsentPromptView` gives the reason and the size of what would be sent.
- When it is used: with Hybrid, `ModelExecutionPlanner` sends an answer whose passages don't
  fit (`!localBudget.fits`) and a Deep Think or Maximum answer drawn from more than one document
  (`complexityRequestsPCC`). With Private Cloud Compute picked, every answer drawn from the documents goes there when it can be used. `cloudConsentDecision` reads no
  mode, so "Allow without asking" (shown as "Allow for Deep Think and Maximum" through 5.6) allows every request.
- What differs before 5.7, said in the text: the setting's name, the search cache, dictation, Spotlight removal,
  web pages, Siri asking first and crash reports (each found with `git log -S` against the `v5.6.0` tag).
- iCloud Sync needs Pro or Lifetime (`effectiveTier.isAtLeast(.pro)`).
- A web page comes from Save a Web Page, the Link field of Add to Library, or a web address pasted on the Documents
  screen: the three callers of `WebPageFetchService.fetch`. A page shared from another app's share sheet is a fourth way
  in, since 5.7, and the policy names it. The share extension only writes the address to the app group's inbox
  (`SharedInbox`), and the app downloads it the way it does a pasted address (`SharedInboxImport`,
  `PastedContentStaging.stage`).
  `[evidence_level: code_verified, confidence: high, evidence_source: PastedContentStaging.swift:123,
  ScreenAwarenessIntents.swift:122, AddToLibraryIntent.swift:77, SharedInboxImport.swift]`
- A crash report (`CrashReports.fields`) holds the versions, the device model, how the app ended, the app's two state
  domains (import and answer) and the call stack, and leaves out an exception's message and the memory region
  description. About can email its summary or share the whole file.
- Dictation is `DictationTranscriber`, on the device. Turning off Spotlight Indexing calls
  `deleteAllSearchableItems`. Deleting a library removes each of its documents, which clears their passages, keyword
  rows and Spotlight entries (`LibraryDeletion`).
- Language data for the Atlas: `AtlasLabeling.loadWordClasses` calls
  `NLTagger.requestAssets(for:tagScheme:)` with a language code and `.lexicalClass` only, for the eight languages in
  `languagesWithWordClasses` that the device lacks, once a launch. Nothing from the library goes with it.
- Cached questions and the passages found for them (`semantic_query_cache`) are deleted from 5.7 once the
  documents or the app's version change (`RAGService.deleteUnreachableCachedSearches`). Through
  5.6 nothing deleted them, and they stayed after their library was gone. The policy says what each version does.

`[evidence_level: code_verified, confidence: high, evidence_source: the files named above, read 2026-10-15;
git log -S'showingPrivacy = true' for the button]`

## 7. An action's engine reads the saved plan

A Shortcuts or Siri action that runs while the app is closed makes its own engine (`IntentSupport.engine`), which has no
entitlement store. Its document check reads `EntitlementStore.savedDocumentAllowance`, from `savedEntitlementSnapshot`: the plan, the document
packs not yet expired and any legacy protection, as the app's store last saved them, built by the store's own
`buildSnapshot`. Until 5.7 that check used `QuotaPolicy.documentLimit()`, whose default is the free plan, so Add to
Library refused a Pro or Lifetime library of five documents or more. The library limit reads the saved plan too
(`currentLibraryLimit`). `[evidence_level: test_verified
(SavedEntitlementSnapshotTests), confidence: high]`

## 8. What a development build records about plans

Debug builds write three events about plans to a journal on the device (`VerificationJournal`), so a roadmap row about plans can be closed from it. Release builds don't.

- `billing.tier`, when the app starts and on each change: the plan Settings shows, StoreKit's plan, the protection and the plan before.
- `plan.documentCheck`, when Add is asked for: what the plan counted, its limit, and whether it was allowed.
- `plans.redeemCode`: how a redemption ended (redeemed, closed, canceled or failed), and never the failure's text.

`[evidence_level: code_verified, confidence: high, evidence_source: ContentView.swift recordBillingTier, DocumentLibraryView.swift presentDocumentPickerOrUpgrade, PlanUpgradeSheet.swift]`

## Corrections

What this page said before, word for word, newest first. Each entry has the note that corrected it. The text above is the corrected version.

- **2026-12-24, section 6, the opening (how the screen is reached).** *Added 2026-10-14, for 5.7; rewritten 2026-10-15.* The in-app privacy policy carries the same sections as gunndamental.com/openintelligence/privacy/ (gunzino.me until 2026-11-06). `scripts/privacy_policy.py` writes both from one text, and with them Gunzino's hand-written copy of the page, which its deploy compares the built page with (`Docs/ai/RUNBOOK.md`, "Changing the privacy policy"). Settings, About opens it with a Privacy Policy row. From 2026-05-28 (`a666a9b`) until then nothing opened it: the Plans screen's Privacy Policy button became a link to the website, and `PlanUpgradeSheet.showingPrivacy` is gone (corrected 2026-12-24). The Plans screen keeps the website link. Nothing about plans, prices or limits changed.
- **2026-11-24, section 6, the note of that day on the policy text.** *2026-11-24:* The text describes versions 5.8 and 5.9 (it said 5.7), gained a Conversations line under Storage and retention (5.8: deleting a library deletes its conversation memory, `ContainerService.deleteContainer` calling `ConversationMemoryService.removeMemory`; 5.9: a question about named documents neither reads nor adds to it, `ConversationContextRules.usesConversation`) and a clause on what a question about named documents sends to Private Cloud Compute (no earlier conversation, from 5.9), and Your controls names Settings, Model & Privacy, Private Cloud Compute. This time the script was run, so the Gunzino copies carry the 2026-11-16 and 11-17 wording too. `[evidence_level: code_verified, confidence: high]`
- **2026-11-17, section 6, the note of that day on the policy text.** *2026-11-17:* Model & Privacy shows the permission as a row of three buttons under the heading "Private Cloud Compute", with no "When to allow it" label, so the same two places now say "Settings, Model & Privacy, Private Cloud Compute" (`PrivacyPolicyView` and `scripts/privacy_policy.py`, edited by hand; the script was not run, so the Gunzino copies still say the older wording until it is). The three choices keep their names. `[evidence_level: code_verified, confidence: high]`
- **2026-11-16, What the plans screen lists, the four dated notes of 2026-11-14 and 2026-11-15, folded into one list.** **Where the plans screen opens from on a Mac (2026-11-14).** `PlanUpgradeSheet` is presented by the Settings list (`SettingsView.body`). On macOS a pushed Settings page replaces the list, so View Plans on Plan & Usage, and the upgrade buttons on Intelligence Mode and Libraries & iCloud, did nothing there. Each Settings page presents the sheet itself on macOS (`detailScroll` in `SettingsView+List.swift`), and the sheet has a Mac size. Seen on the owner's Mac before and after. `[evidence_level: measured, macOS 27]` **The side-by-side table (2026-11-14).** Under the three cards the screen now prints "Free, Pro and Lifetime": one row for each thing a paid plan changes, with what each plan has of it, the buyer's own plan marked "(yours)" (`PlanBenefits.comparison`, `PlanUpgradeSheet.planComparisonSection`). Five rows: Maximum mode, documents, libraries, conversations in each library, watched folders. The conversation limit (`QuotaPolicy.evidenceThreadLimit`: 5 on Free, 20 on Pro, unlimited on Lifetime, checked in `RAGService+ChatHistory.swift`) had been gated since before 5.8 and appeared on no screen, in no bullet and not in the matrix above; it is now a bullet on every paid card too, in the Terms' plan list and in the App Store description, with watched folders beside it. iCloud Sync stays out of the table for the reason above. `testTheComparisonListsEveryPaidGate` holds the rows to `QuotaPolicy`. `[evidence_level: code_verified, confidence: exact, evidence_source: PlanBenefits.swift, QuotaPolicy.swift; not yet built or run]` **What the screen holds, and how it is reached (2026-11-15).** The Plan & Usage row in Settings, and the Plan block of the Settings list's top panel, open the plans screen in one tap; the Plan & Usage page is gone and its usage panel (documents, libraries, chats in the open library, Maximum left today) opens the screen, from counts Settings passes (`PlanUsage`); opened from anywhere else the panel states the plan's limits. In order: the reason it opened (not from Settings), the panel, the launch sale as one caption line when `LaunchSale` confirms one, the three plan cards with their live prices, bullets and buy buttons, the "Free, Pro and Lifetime" table, then restore, manage subscription and redeem a code as links, the store rating (the privacy label moved under the panel the same day, below), the auto-renewal terms and the EULA and privacy links. Removed: the hero, the sale and social-proof banners, the "What you get" list (`PlanBenefits.highlights`), the three-slide carousel and the "Built for personal research" tip; the cards and the table said the same. The entry points that open the sheet elsewhere (limits, Maximum running out, watched folders, the sale banner, onboarding) are unchanged, each with its `PlanUpgradeEntryPoint`. On a Mac the Settings pages still present the sheet themselves (`detailScroll`), now for the upgrade buttons on Intelligence Mode and Libraries & iCloud. `[evidence_level: measured, iOS 27 Simulator screenshots; build_verified, macOS]` **Order, privacy line and the success haptic (2026-11-15).** The cards run Pro (Annual), Pro (Monthly), Lifetime (`planOptions`), so the one filled button, Annual's, is the first plan; until then Monthly came first. The line "App Store privacy label: Data Not Collected" sits directly under the "Your plan" panel as one caption, not in the footer; the store rating stays in the footer. A purchase that returns a transaction (`BillingService.purchase` is nil for pending and cancelled), and a restore that leaves a paid `effectiveTier`, add one to `completedPurchases`, which drives `DSHaptics.success()` from `.onChange` on the sheet (it was `.sensoryFeedback(.success, trigger:)` until 2026-11-16, moved so the X-Ray's Taptic Engine counts it): one haptic, with the panel's figures changing at the same moment. `EntitlementStore` is read, not changed. `[evidence_level: code_verified, confidence: exact, evidence_source: PlanUpgradeSheet.swift; order and privacy line measured in iOS 27 Simulator screenshots; the haptic was not felt, since the Simulator plays none and no purchase was made]`
- **2026-11-16, section 6, the note of that day on the policy text.** *2026-11-16:* Settings' Apple Intelligence and Private Cloud Compute pages became one page, Model & Privacy, so the two places the text names the "When to allow it" setting say "Settings, Model & Privacy" (`PrivacyPolicyView` and the source text in `scripts/privacy_policy.py`, edited by hand in both). The script was not run, because it also writes the Gunzino repository's two copies of the page: until it is run there, the website still says "Settings, Private Cloud Compute". Nothing else in the policy changed. `[evidence_level: code_verified, confidence: high]`
- **2026-11-15, What the plans screen lists. The "What you get" list was removed from the screen that day.** Added 2026-11-02. The bullets and the "What you get" list are in `PlanBenefits.swift`, built from `QuotaPolicy`, and `PlanBenefitsTests` holds them to the rule above. Watched folders are gated, so they are listed: a lapsed plan stops the checks and everything imported stays. iCloud Sync is gated too (`hasICloudSyncAccess`, `ContainerSettingsSheet.swift`) and is **deliberately not listed yet**: roadmap row `3ca49a74d54f8103b69be921f0335171`, which records real data loss from sync, closes only when the iPhone and the Mac use one library through a session and the conflict-copy count doesn't grow. The baseline read off the owner's phone on 2026-11-02 is 519 conflict copies. Until that passes, the app doesn't advertise sync harder. `testICloudSyncWaitsForTheTwoDeviceCheck` fails on the day the bullet is added, as a reminder to confirm it.
- **2026-11-15, Readable at every text size. The hero, the banner and the story slides it names were removed from the screen that day.** Added 2026-10-16, from Apple's accessibility audit and the screenshots of the plans sheet in light and dark at the default and the largest text sizes. The subheading under the headline is in the readable gray (`DSColors.secondaryText`, 5.23 to 1 measured, was 3.48); the privacy-label banner's words are in the label color with the purple kept in its icons (gray on its purple tint measured 3.34 to 1); each story slide's second line is in the label color on its tint; and the title is inline at accessibility sizes, where the large title was cut to "Workspace...". Prices, labels and comparisons are unchanged.
- **2026-11-04, Entitlement Reconciliation & Legacy Protection, which plan the screens show.** **Screens read the effective tier (5.8, 2026-11-04).** `effectiveTier` is the tier with protection counted; `activeTier` is only what StoreKit sells now. The plans sheet (`PlanUpgradeSheet`) read `activeTier` for "Current plan", each plan card's already-unlocked state and its analytics, so a protected person (the owner's iPhone) saw "Current plan: Free" and was offered Pro and Lifetime while Plan & Usage said Lifetime. All three read `effectiveTier` now. Settings reads `activeTier` only to say why the tier is Lifetime ("Grandfathered from prior purchase"). `[evidence_level: code_verified, confidence: high, evidence_source: PlanUpgradeSheet.swift; SettingsView.swift subscriptionStatusText]`
- **2026-10-22, section 7, a release note of that day.** **5.7, 2026-10-22.** The plan screens (`PlanUpgradeSheet`, `LaunchSaleBanner`) took the app-wide visual standard (colour, spacing, corners) with their text sizes unchanged. No price, plan, limit or purchase path changed (`ui_wiring_check.py` OK). `[evidence_level: build_verified, confidence: high]`
- **2026-10-20, section 6, what uses `URLSession`.** cookies), by `AppStoreRatingSnapshot`, and by `AdapterManager`, which nothing calls (removed in 5.7 on 2026-10-20); `LocalOpenAIServerLLMService.swift` is inside `#if false`.
- **2026-10-01, section 5, Regular prices, the note on the subscription prices.** **Changed 2026-10-01, subscriptions.** On 2026-09-29 the owner scheduled Pro Annual at $24.99 (was $29.99) and Pro Monthly at $4.99 (was $5.99) from 2026-10-01, in App Store Connect's price editor, which recalculated every storefront from the US price: Annual goes down in 161 storefronts and Monthly in 166, none goes up, and the rest keep their current price. Existing subscribers renew at the lower price; Apple offers no way to preserve a higher one. The columns below are the scheduled 2026-10-01 prices read back from the API. At these prices Annual is 5.0 times Monthly, as before, so the saving stays 58% where both prices moved together. Through 5.4 the paywall hardcoded that figure as a bullet; from 5.5 it is computed per storefront (§2, "What each plan says against the others"). The local `StoreKitConfiguration.storekit`, which only Xcode and the simulator read, carries the same US prices from 2026-09-29 at the owner's word: $4.99, $24.99 and $49.99, Lifetime named "Lifetime", the product descriptions App Store Connect has in review, and no introductory offer (App Store Connect lists none on either subscription, read the same day). Loaded in a StoreKit test session on the iOS 27 simulator, it returned exactly those three prices. The annual win-back offer is now $14.99 for the first year (`winback_annual_2026_1499`, 2026-10-01 to 2027-10-01, every storefront). The $19.99 offer it replaces cannot be ended through the API while live (HTTP 409) and stays until 2027-09-24; App Store Connect states that where offers overlap "the best offer will be shown". The monthly win-back ($2.99 a month for three months) is unchanged. `[evidence_level: measured, confidence: exact, evidence_source: GET /v1/subscriptions/{id}/prices per territory and /v1/subscriptions/6756638919/winBackOffers, read 2026-09-29 after the changes; App Store Connect price-change confirmation screens]`
- **2026-09-30, section 5, Regular prices, the note on the Lifetime price (also added to on 2026-10-17).** **Changed 2026-09-30.** The owner set the standing Lifetime price to $49.99 on 2026-09-29, effective the day the launch sale ended, so the price went from the $39.99 sale straight to $49.99. It was $59.99 before the sale (59.99 GBP, 69.99 EUR, 79.99 CAD, 99.99 AUD, 5900 INR, 10000 JPY, 399.90 BRL, 1299 MXN). The Lifetime column below is Apple's equalization of the $49.99 price point, read before the write; Pro Annual is unchanged. The schedule written was `[null to 2026-09-30] 39.99` and `[2026-09-30 to null] 49.99`, read back identical, and the schedule it replaced is `.sale-snapshots/20260929T192514Z-pre-lifetime-4999.json` (`scripts/schedule_sale.py --restore <that file> --confirm` undoes it). Before the next sale, set `REGULAR_PRICE` in `scripts/schedule_sale.py` and `LaunchSale.regularLifetimePrices` to these prices; the script refuses to write while its constant says 59.99, and the single-amount-per-currency property below has not been re-checked for the new price point. **Done 2026-09-29 for 5.5:** both now hold these prices (`REGULAR_PRICE = 49.99`), and `scripts/verify_sale_prices.py` reported every recorded currency matching the schedule's open-ended $49.99 interval, with no currency carrying two prices across the 28 territories it checks. **That was not enough.** Read across all 175 territories the same day, the $49.99 point does not resolve to one price per currency: USD is 49.99 in 87 territories and 59.99 in 22 (ALB ARM AZE BEN BLR BRB CIV CMR COG GEO GHA ISL KEN MAR MDA MUS NPL SEN UGA UKR ZMB ZWE), and EUR is 59.99 in 24 and 49.99 in one (MNE). `LaunchSale` keys by currency, so in a future sale window Montenegro would be told its regular EUR 49.99 was reduced from EUR 59.99. No build is exposed, because the only window closed on 2026-09-30 and a new sale needs a new build. Before the next sale, key the table by territory or leave USD and EUR out, and make `scripts/verify_sale_prices.py` read every territory rather than its 28. **Done for 5.7 (2026-10-17):** `LaunchSale.regularLifetimePriceExceptions` holds those 23 territories with the currency each was read in, and `regularLifetimePrice(currency:territory:)` gives a listed territory its own price, any other its currency's, and USD or EUR nothing until the storefront's country is known (`StorefrontTerritory`, read from `Storefront.current` when the app comes to the front and when the plans screen opens). `scripts/verify_sale_prices.py` reads every territory's currency from `/v1/territories` and compares each open-ended price with what the app would show there; its first run, on 2026-10-17, found 175 territories, 141 matching, 34 with no recorded price (no banner there) and 0 that differ. `[evidence_level: test_verified (LaunchSaleTests), confidence: high for the table, medium for the storefront read, which no sale has exercised; evidence_source: LaunchSale.swift]` `[evidence_level: measured, confidence: exact, evidence_source: open-ended rows of /v1/inAppPurchasePriceSchedules/6756638872/automaticPrices and manualPrices, 175 territories, grouped by /v1/territories currency, 2026-09-29]` `[evidence_level: measured, confidence: exact, evidence_source: POST /v1/inAppPurchasePriceSchedules and GET .../manualPrices, 2026-09-29 12:25 PT; /v1/inAppPurchasePricePoints/<49.99 USA>/equalizations]`
- **2026-09-29, the title and the opening blocks.** # Docs/BILLING_AND_LIMITS.md — verified at v4.4, quota matrix re-verified at v5.3 **Documentation status:** Verified for OpenIntelligence v4.4 on 2026-06-30. Product identifiers and the Document Pack status re-checked against source on 2026-08-05. **The §2 quota matrix was re-read against source on 2026-09-20 and every figure matches**; the grandfathering rule in §4 changed for 5.5 on 2026-09-29 (only a Lifetime purchase, or a subscription begun before 2026-09-30, earns permanent protection), and §4 gives the lines; until 2026-09-29 this line said §4 was **not** re-verified. Shipped and in-development versions are not restated here: `Docs/SHIPPED_VERSION.json` is the per-platform record, because a version written into this header goes stale with each release. Corrected 2026-09-29; from 2026-09-22 this line said 5.3 was shipped and 5.4 open, which stopped being true when 5.4 went live on both platforms on 2026-09-24. `[evidence_level: artifact_derived, confidence: high, evidence_source: Docs/SHIPPED_VERSION.json (app_store 5.4, preparing 5.5, updated 2026-09-28; its 2026-09-24 note records both platforms READY_FOR_SALE); git blame of this line (8378a3e, 2026-09-22)]` **Document Pack Add-On is no longer sold (see §3).** `doc_pack_addon` is absent from `OpenIntelligence/Resources/StoreKit/StoreKitConfiguration.storekit` and has no paywall UI. The `BillingProduct.documentPackAddOn` case, the cap logic, and the `legacyDocumentPackOwner` protection state are deliberately retained so existing owners keep their capacity. `StoreKitBillingService` still requests the id via `BillingProduct.allCases`, and StoreKit simply omits an unavailable product from the result, so nothing fails. `[evidence_level: code_verified, confidence: exact, evidence_source: StoreKitConfiguration.storekit, BillingProduct.swift, PlanUpgradeSheet.swift, StoreKitBillingService.swift:42]` **Source of truth:** The code. The codebase audit this line used to cite, in `Docs/AUDIT/`, is not in the repository (`Docs/AUDIT/` is gitignored). This document describes the billing tiers, StoreKit 2 product identifiers, and resource quota boundaries as audited in the OpenIntelligence v4.4 codebase.
- **2026-09-29, Entitlement Reconciliation & Legacy Protection, the first point.** **Grandfathering Protection:** A sticky paid-history protection state (`LegacyProtectionState`) resolves the effective tier to Lifetime whatever the current StoreKit tier (`EntitlementStore.swift:205`, `:267`). **Changed for 5.5 on 2026-09-29.** Only two things earn `.historicalPaidPurchase` now, through `EntitlementStore.protectionEarned(by:originalPurchaseDate:isRevoked:)` (`:242`): a Lifetime purchase (`lifetime_cohort`), and a Pro subscription whose original purchase date is before 2026-09-30 00:00 UTC (`subscriptionProtectionCutoff`, `:235`). A subscription that begins later gives Pro while it is active and nothing permanent, and a refunded transaction earns nothing. The launch reconcile ([EntitlementStore.swift](../OpenIntelligence/Services/Billing/EntitlementStore.swift#L404)), the StoreKit history scan for a new device or reinstall (`:461`) and each purchase or restore (`:595`) all apply that one rule. Protection already stored on a device is never lowered. - **Why the cutoff:** through 5.4 every paid purchase earned the protection, a free trial included, so a month of Pro, or a trial that never converted, became Lifetime for good. The owner decided on 2026-09-29 that people who got it that way keep it; see `Docs/ai/DECISIONS.md`, 2026-09-29. Whether a subscription that lapses and is bought again keeps its first original purchase date is not verified; Apple documents that `originalID` stays the same across renewals and restores. - **Still true:** `.legacyDocumentPackOwner`, for owners of the discontinued Document Pack (§3), also resolves to Lifetime; a refund does not clear protection that was already stored (`handleRevocation`, `:620`). `[evidence_level: code_verified, confidence: exact, evidence_source: EntitlementStore.swift:205, 235, 242-258, 267, 404-445, 461-484, 595-610, 620; MonetizationPolicy.swift:22-27; EntitlementProtectionTests (8 tests); Transaction.originalPurchaseDate in the Xcode 27 iOS StoreKit swiftinterface; developer.apple.com/documentation/storekit/transaction/originalid, read 2026-09-29]`
- **2026-09-29, Entitlement Reconciliation & Legacy Protection, simulated purchases.** **Local Simulation:** In `DEBUG` builds, on a device as well as in the simulator, the app supports simulated billing overrides using `simulateDebugPurchase(_:)` to bypass StoreKit connection failures (corrected 2026-09-29: this said simulator builds; the gate is `#if DEBUG` alone, `EntitlementStore.swift:492-553`).
- **2026-09-29, section 5, one price per currency. True of the $59.99 schedule only.** For the $59.99 schedule (corrected 2026-09-29: not for the $49.99 one, see above): across all 177 generated Lifetime territory prices, every currency resolves to exactly one amount, which is what makes `LaunchSale` safe to key by currency rather than territory. That is a property of this price schedule and not a guarantee from Apple, so `scripts/verify_sale_prices.py` re-checks it and reports drift. `[evidence_level: measured, confidence: exact, evidence_source: /v1/inAppPurchasePriceSchedules/6756638872/automaticPrices (177 rows) and /v1/subscriptions/6756638919/prices (175 rows), grouped by currency, read 2026-09-09]`
- **2026-09-22, the note above section 1.** **Correction, 2026-09-22.** The free tier's three Maximum runs a day were documented and displayed but never consumed: the store's `consumeIfAllowed` had no caller from 2026-05-12 until 5.4. From 5.4, `ChatScreen.sendMessage` spends a run before dispatch and the blocked state shows the existing dialog. Every figure in the matrix below was true as a limit and false as an enforcement for that period. `[evidence_level: test_verified, confidence: exact]`
- **2026-09-18, section 5, Why only Lifetime is ever discounted, the free trial.** **Pro Annual's 7-day free trial was withdrawn on 2026-09-18.** [Sales figures taken out of this entry on 2026-12-24. They're in the app's own sales records, which aren't in this repository.] The app stopped advertising the trial that day (`PlanUpgradeSheet`), and the introductory offer, one per territory in App Store Connect, 175 in all, is removed by the owner (an agent's deletion was blocked by the harness). Until it is removed, the store's own purchase sheet still shows the trial; the app under-claims rather than over-claims in the meantime. Existing trialists are unaffected by the removal. **Done 2026-09-18:** all 175 per-territory offers were deleted through `DELETE /v1/subscriptionIntroductoryOffers/{id}`, verified by re-listing the subscription's `introductoryOffers` and getting zero. Pro Annual now has no introductory offer of any kind, so it could take one again in future; the reason below is why it still takes no sale.
