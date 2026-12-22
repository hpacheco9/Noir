# NOIR

Personal expense tracker for iPhone and iPad. SwiftUI + SwiftData, iOS 26.0+, Swift 5 mode, default actor isolation `MainActor`, approachable concurrency on. Only third-party package: RevenueCat.

**This file is the only set of project rules for NOIR.** The global `~/.claude/CLAUDE.md` was written for a different project: ignore its rules here, along with the MCXIOS skills (`commit-msg`, `work-item`).

## Build and test
- Project `NOIR.xcodeproj`, scheme `NOIR`. Targets: `NOIR`, `NOIRWidget`, `NOIRTests`.
- Folders are synchronized with Xcode: new files join their target automatically, so don't edit `project.pbxproj` to add them.
- Tests use Swift Testing (`@Test`, `#expect`), not XCTest:

```bash
xcodebuild test -project NOIR.xcodeproj -scheme NOIR -destination 'platform=iOS Simulator,name=<simulator>'
```

## Folders
- `NOIR/Root`: app entry, `AppGate` (onboarding / loading / paywall / app, decided by `RootScreen.resolve`), `RootView` (tabs).
- `NOIR/Features/<Feature>`: views and view models (Main = Home, Dashboard, Search, Expense, Settings, Onboarding, Paywall).
- `NOIR/Components`: views shared by features.
- `NOIR/Router`, `NOIR/Routes`: navigation.
- `NOIR/Repository`: data access, `Models/` (SwiftData), `DTOs/` (`Sendable` values).
- `NOIR/Services`: notifications, purchases, widget publishing.
- `NOIR/AppIntents`: Shortcuts and Apple Pay automation.
- `NOIR/Utils`: localization, string catalogs, preferences, extensions, helper types.
- `Shared`: compiled into both the app and the widget. No RevenueCat or app-only types here.
- `NOIRWidget`: month total widget and the Add Expense control.

## Architecture
View → `@Observable` view model → `ExpenseRepositoryProvider` → `ExpenseRepository` (`ModelActor`) → SwiftData.

### Data
- App code reaches the repository with `provider.perform { try await $0.… }`, which runs off the main actor. Exception: `ExpenseIntentSaver` inserts with its own `ModelContext`.
- Never let a `@Model` object leave the repository: return DTOs, and identify expenses by `PersistentIdentifier`.
- In the repository, save with `commit()`, which rolls back on failure.
- A new `@Model` must be added to the schema in `NOIRApp.sharedModelContainer`. There is no versioned schema or migration plan: give new properties default values.
- Amounts are stored as `Double` and summed as `Decimal`. Validate with `Expense.isValidAmount`.
- Categories are string keys: a built-in raw value or `custom:<uuid>`. Unknown keys fall back to `food`. Never change existing raw values (`shopping` is stored as `"clothing"`). Edits to built-ins live in `BuiltInCategoryOverride`.

### Overview memos
Home chart totals are cached per period in `OverviewMemoStore` and updated from rows with a newer `createdAt`.
- Repository writes to expense dates, amounts or rows must be wrapped in `beginWrite()` and `finishWrite(old:new:)`, or `cancelWrite()` on failure.
- Never edit an expense's `createdAt`.

### Refreshing screens
After a write, post `.expensesDidChange`, `.categoriesDidChange` or `.recurringDidChange`; screens and the widget publisher listen for them. Category changes that affect how expenses look post both of the first two.

### View models
- `@Observable final class` with a `State` enum (`loading`, `empty`, `loaded`, `failed`) where the screen loads data.
- Loads and saves are injectable closures (`Loader`, `Saver`, `Deleter`) so tests control timing and failures.
- Overlapping loads are guarded by a request ID: only the newest result is applied.

### Navigation
- One `Coordinator` (`ObservableObject`) per tab; each modal gets its own child coordinator.
- Add a screen as a `RouteRepresentable` factory in `Routes.swift` with a unique `routeId`, then call `coordinator.navigate(to:)` or `present(_:mode:)`.

### Widget and intents
- The widget never opens the database. The app publishes a `MonthTotalSnapshot` to the App Group `group.henrique-dev.NOIR`.
- Intents save through `ExpenseIntentSaver`, which checks access first. The Apple Pay intent must never stop to ask for a category or card.

### Paywall
- `ProAccess.isPaywallEnabled` is the master switch, currently `false`: everything is unlocked and RevenueCat isn't configured.
- `PurchaseStore` is the source of truth in the app; the widget and intents read the value cached by `ProAccess`.

## Conventions
- **Text:** no literals in views. Add the key to `L10n` (`Localization.swift`; `WidgetL10n.swift` for the widget) and translate it in the string catalog. Languages: en, da, de, es, fi, fr, nb, pt-BR, pt-PT. `StringCatalogCompletenessTests` fails if one is missing.
- **SF Symbols:** through `AssetName`.
- **Currency:** format through `CurrencyPreference`, never directly: each currency uses its own locale.
- **Preferences:** `UserDefaults` keys are constants on their type (`CurrencyPreference.storageKey`), never inline strings.
- **Isolation:** mark pure value types and helpers used off the main actor `nonisolated`.
- **Tests:** in-memory `ModelContainer` with all four models. Isolate defaults with a temporary suite, using the `@TaskLocal` suite names on `OverviewMemoStore`, `SavedCards` and `ExpenseIntentSaver`.

## Git
Work happens on `develop`. Messages use `feat:`, `fix:`, `test:` or `docs:`, with no Jira keys.

## Before release
- `AppLinks`: the privacy and terms links are Apple placeholders.
- `RevenueCatConfig.apiKey` is a placeholder; it must be set before turning the paywall on.
