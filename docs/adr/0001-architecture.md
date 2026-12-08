# ADR 0001: SwiftUI front end with a Rust core

- **Status:** Superseded by [ADR 0002](0002-swift-only.md) on 2026-12-08
- **Date:** 2026-12-08
- **Deciders:** Minyi Kek

## Context

Libri is a native PDF reader for macOS and iPhone (iPad comes nearly free from the iOS target). Beyond reading, the core of the product is active study: highlighting and annotating passages, drawing on pages, and writing **questions** and **concepts** that are linked back to the exact place in the book where they came from, then searched, reviewed and revisited across devices.

We need to decide:

1. What builds the user interface on both platforms.
2. Where the product's logic and data live.
3. Who renders PDF pages.

Forces at play:

- The app must feel native on both Mac and iPhone: text selection, trackpad and touch gestures, Apple Pencil/finger drawing, accessibility, dark mode, system share sheets.
- The study data model (annotations, questions, concepts, links between them, review state) is the long-lived asset. It should be well-tested, platform-independent and outlive any UI rewrite.
- Data must sync between a user's Mac and iPhone without running our own server at first.
- The author wants to use Rust for the core.

## Decision

**UI: SwiftUI**, one multiplatform Xcode project with macOS and iOS targets, dropping to AppKit/UIKit through `NSViewRepresentable`/`UIViewRepresentable` where SwiftUI has no native control (PDF view, PencilKit canvas).

**Core: a Rust crate (`libri-core`)** that owns:

- the domain model: documents, annotations, anchors, questions, concepts, tags, links, review state;
- persistence in SQLite (via `rusqlite`), including schema migrations;
- full-text search over book text and the user's own notes (SQLite FTS5);
- a change log of local edits that the sync layer pushes and pulls;
- export/import (Markdown, JSON, and writing annotations back into a PDF copy).

**Bridge: UniFFI**, packaged as an XCFramework (macOS arm64/x86_64, iOS device, iOS simulator) and wrapped in a local Swift package that the app depends on.

**PDF rendering: Apple PDFKit on the Swift side.** The Rust core does not render pages. Swift extracts page text and selection geometry from PDFKit and hands it to Rust for indexing and anchoring. A Rust PDF engine (pdfium via `pdfium-render`) stays an option for later, for headless jobs such as batch indexing or export, not for on-screen rendering.

**Drawing: PencilKit** overlaid on PDF pages through `PDFPageOverlayViewProvider`, with drawings stored as `PKDrawing` data blobs in the core. PaperKit (macOS/iOS 26+) is tracked as a possible replacement.

**Sync: CloudKit private database via `CKSyncEngine`, driven from Swift.** Rust produces and consumes the record-level changes; Swift talks to CloudKit. PDF files themselves live in the app's iCloud Drive container.

## Consequences

Good:

- Native look and behaviour on both platforms with one UI codebase; PDFKit gives us selection, search highlighting, accessibility and smooth scrolling for free.
- The study model and its rules are in one place, are unit-testable with `cargo test` and can be reused later (Android, web, CLI tools) without touching Swift.
- No server to run; users' data stays in their own iCloud.

Costs and risks:

- Two languages and a build step: every Rust change has to rebuild the XCFramework and regenerate bindings. Mitigated with a single `make` / `cargo xtask` command and a script build phase.
- UniFFI's Swift 6 support is partial (generated async code is not `Sendable`), so the boundary should stay mostly synchronous and coarse-grained, with Swift actors calling into Rust off the main thread.
- PDFKit has known rough edges, notably PencilKit overlays on iOS 26 (touch and zoom/scroll crash reports). We need an early spike to prove the overlay path on real devices.
- CloudKit sync logic (conflicts, deletions, schema changes) is split across the boundary. We keep the rule simple: Rust decides *what* changed and how to merge; Swift only moves records.
- Annotations anchored by PDFKit geometry must survive a different PDF build of the same book. Anchors store page index, quads **and** a text quote with surrounding context so they can be re-found.

## Alternatives considered

- **All Swift (SwiftUI + SwiftData/GRDB).** Fastest to start and fewer moving parts. Rejected because the author wants a portable, Rust-owned core, and SwiftData's CloudKit sync gives little control over conflict rules. Still the fallback if the bridge proves too costly.
- **Rust renders PDFs (pdfium or MuPDF) and Swift only displays bitmaps.** Gives identical rendering everywhere and full control, but throws away PDFKit's selection, accessibility and scrolling, which we would have to rebuild. MuPDF is also AGPL (commercial licence otherwise). Kept as a later option for headless work only.
- **swift-bridge instead of UniFFI.** Lighter, inline bridge definitions and good async story, but smaller community and pre-1.0. UniFFI has wider production use and `cargo-swift` tooling for XCFramework packaging.
- **Cross-platform UI (Tauri, Flutter, Compose Multiplatform).** Rejected: weaker Pencil/PencilKit and PDF selection integration, and less native feel, which matters most for a reading app.
