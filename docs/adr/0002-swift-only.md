# ADR 0002: Build Libri entirely in Swift

- **Status:** Accepted
- **Date:** 2026-12-08
- **Deciders:** Minyi Kek
- **Supersedes:** [ADR 0001](0001-architecture.md) (SwiftUI front end with a Rust core)

## Context

ADR 0001 split Libri into a SwiftUI app and a Rust core that owned the study data model, SQLite storage, search and the sync change log, joined by UniFFI and shipped as an XCFramework.

On review, the Rust core buys us very little for this product:

- Libri targets **only Apple platforms** (macOS, iPhone, and iPad for free from the iOS target). There is no Android, Windows or web version planned, so there is no second consumer of a shared core.
- Everything the core was going to do already has a first-class Swift answer: PDFKit for rendering and text, PencilKit for ink, SQLite (with FTS5) through GRDB or SwiftData for storage and search, and CloudKit's `CKSyncEngine` for sync.
- The Rust plan was already leaving all the platform-heavy parts (rendering, drawing, CloudKit) in Swift. The Rust side was mostly CRUD, queries and merge rules, which are not where the hard problems are.

## Decision

Build the whole app in **Swift**, with **SwiftUI** for the interface and Apple frameworks underneath:

- **UI:** one multiplatform SwiftUI project (macOS + iOS), using `NSViewRepresentable`/`UIViewRepresentable` to host `PDFView` and `PKCanvasView`.
- **PDF:** PDFKit for rendering, selection, page text and outline.
- **Ink:** PencilKit overlaid via `PDFPageOverlayViewProvider`; PaperKit (26+) tracked as a later upgrade.
- **Storage and search:** SQLite through **GRDB**, with **FTS5** tables for book text and notes. The domain model lives in a local Swift package (`LibriKit`) so it is unit-testable without the UI.
- **Sync:** CloudKit private database via `CKSyncEngine`. Start by evaluating Point-Free's **SQLiteData** (built on GRDB, wraps `CKSyncEngine`); write our own thin `CKSyncEngine` layer over GRDB if it doesn't fit. PDFs sync as files through the app's iCloud Drive container.

## Why Rust was rejected

- **Bridging overhead.** Every model type and call crosses an FFI boundary with generated bindings. UniFFI's Swift 6 support is partial (async code isn't `Sendable`), which would push awkward patterns into a Swift 6 codebase.
- **Build complexity.** A Rust toolchain, four or more cross-compile targets, `lipo`, `xcodebuild -create-xcframework`, binding regeneration and a wrapping Swift package, all of which must be kept in step with Xcode and OS releases.
- **Two languages to debug.** Crashes and data bugs can be on either side of the boundary, and Xcode's debugger and Instruments see Rust as opaque C symbols.
- **No cross-platform need.** The main payoff of a Rust core is reuse on other platforms, which Libri does not plan for.
- **Split sync logic.** Sync would have had merge rules in Rust and CloudKit calls in Swift; keeping both in Swift is simpler to reason about and test.

## Consequences

Good:

- One language, one toolchain, one debugger. `swift test` covers the model and storage; Xcode previews work everywhere.
- Fewer moving parts in CI and when upgrading Xcode or OS versions.
- Direct use of Swift concurrency, Observation and SwiftUI data flow with the storage layer.

Costs and risks:

- If Libri ever goes to Android, Windows or the web, the model and sync logic would need porting (GRDB-based code is not reusable there today). We accept this; keeping the model in a UI-free `LibriKit` package limits the damage.
- Still carried over from ADR 0001: PencilKit-over-PDFKit bugs reported on iOS 26 need an early spike on a real iPhone, and anchors must store text quotes as well as page geometry so annotations survive a different copy of a book.

## Alternatives considered

- **Rust core via UniFFI** (ADR 0001): rejected for the reasons above.
- **SwiftData with automatic CloudKit sync:** least code to start, but no FTS5 full-text search, little control over when and how sync happens, CloudKit schema rules (no unique constraints, all relationships optional), and developer reports of stalled initial syncs. Kept as a fallback if GRDB proves to be more work than it's worth.
- **Core Data + `NSPersistentCloudKitContainer`:** mature, but older API style and the same sync-control limits as SwiftData.
