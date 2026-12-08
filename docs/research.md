# Libri research: how to build it

Research notes behind [ADR 0001](adr/0001-architecture.md). Written 2026-12-08; check the linked sources again before relying on version numbers.

Goal: a native macOS and iPhone PDF reader where you can highlight, draw and comment on pages, and write **questions** and **concepts** tied to passages, then find and review them later on any device.

---

## 1. PDF rendering

| Option | Where it runs | Pros | Cons |
|---|---|---|---|
| **PDFKit** (Apple) | Swift | Built in on macOS and iOS; text selection, search highlights, accessibility, smooth zoom/scroll, thumbnails, annotation objects, `PDFPageOverlayViewProvider` for per-page overlays | Apple-only; rendering quirks vary by OS release; recent forum reports of PencilKit-overlay bugs on iOS 26 and annotation regressions on 27 |
| **pdfium** via [`pdfium-render`](https://github.com/ajrcarey/pdfium-render) | Rust | Chrome's engine, BSD licence, good text extraction and rendering, can be statically linked (`PDFIUM_STATIC_LIB_PATH` + `static` feature) | We ship and update a large C++ binary per platform (prebuilt iOS/macOS builds from `pdfium-lib`); we'd have to rebuild selection, scrolling, accessibility ourselves |
| **MuPDF** | Rust (C bindings) | Fast, small, excellent rendering, also EPUB | AGPL unless you buy a commercial licence |

**Recommendation:** render with PDFKit. Use pdfium in Rust only if we later need headless jobs PDFKit can't do well (bulk indexing in the background, server-side or non-Apple ports). The app can extract text per page with `PDFPage.string` / `PDFSelection` and pass it to Rust for indexing.

## 2. Swift ↔ Rust interop

**UniFFI** ([docs](https://mozilla.github.io/uniffi-rs/latest/swift/overview.html), [changelog](https://raw.githubusercontent.com/mozilla/uniffi-rs/main/CHANGELOG.md)) is the choice.

- Annotate Rust with `#[uniffi::export]`, `#[derive(uniffi::Record)]`, `#[derive(uniffi::Object)]`; no separate UDL file needed (proc-macro mode).
- Latest is v0.32 (June 2026). Async is supported, but Swift 6 support is partial: generated async code isn't `Sendable` (issue #2448). Keep the API synchronous and call it from a Swift `actor` on a background executor.
- Errors map to Swift `throws` via `#[derive(uniffi::Error)]`.
- Callback interfaces (`#[uniffi::export(callback_interface)]` / foreign traits) let Rust call Swift, e.g. for "sync has pending changes".

**Packaging:**

1. Add targets: `aarch64-apple-darwin`, `x86_64-apple-darwin`, `aarch64-apple-ios`, `aarch64-apple-ios-sim` (plus `x86_64-apple-ios` only if Intel simulators matter).
2. Build `staticlib` for each, `lipo` the two macOS slices together.
3. `xcodebuild -create-xcframework` with the macOS, iOS and iOS-simulator libraries and the generated headers/modulemap.
4. Wrap the XCFramework plus generated `LibriCore.swift` in a local Swift package (`LibriCoreKit`) the app imports.

[`cargo-swift`](https://github.com/antoniusnaumann/cargo-swift) automates steps 2 to 4 (pin its version to your UniFFI version). A hand-written `build-xcframework.sh` is also fine and easier to debug.

**Alternative:** [swift-bridge](https://github.com/chinedufn/swift-bridge) (inline bridge module, supports async and generics, v0.1.x). Good, but smaller ecosystem; not worth it unless UniFFI becomes a blocker.

Note: Rust isn't installed on this Mac yet. Install with `rustup` before the first spike.

## 3. Annotation and study data model

Core entities (Rust structs, SQLite tables):

- **Document**: id (UUID), content hash (SHA-256 of the file), title, author, page count, file bookmark/iCloud path, added/opened timestamps.
- **Anchor**: where something points in a document. Stores
  - `page_index`
  - `quads` (selection rectangles in PDF page space, not screen space)
  - `quote` (exact selected text) plus `prefix`/`suffix` (≈32 chars either side)
  - optional `char_range` into the extracted page text
  
  This mirrors the W3C Web Annotation "TextQuoteSelector + position" idea, so anchors can be re-found if the user swaps in a different edition or a re-OCR'd file.
- **Annotation**: id, document id, anchor, kind (`highlight`, `underline`, `note`, `ink`), colour, body text, ink data (`PKDrawing` bytes), created/updated/deleted.
- **Question**: id, text, answer (optional), status (`open`, `answered`), anchors (one or many), linked concepts.
- **Concept**: id, name, definition, aliases; many-to-many with anchors, questions and other concepts (a small personal knowledge graph).
- **Tag** and join tables.
- **Review state** (later): spaced-repetition fields on questions (e.g. FSRS: stability, difficulty, due date).

Rules:

- Every row has a UUIDv7 id, `updated_at` (hybrid logical clock), `deleted_at` (tombstone). No hard deletes before sync has acknowledged them.
- Keep user data in our SQLite store, **not** inside the PDF. Offer "Export annotated PDF" that writes standard PDF annotations into a copy. This keeps the original file untouched and makes sync small.

## 4. Storage

- **SQLite** through `rusqlite` (bundled feature, so FTS5 is compiled in and versions match on every platform).
- Migrations with `rusqlite_migration` or `refinery`.
- WAL mode; one writer connection owned by the core, readers as needed.
- Database lives in the app container (Application Support); PDFs in the iCloud Drive ubiquity container so they sync as files.

## 5. Sync: iCloud / CloudKit

- **PDF files:** iCloud Drive app container (`NSFileCoordinator`, `NSMetadataQuery` to see downloads). Identify books by content hash so the same book on two devices matches.
- **Study data:** CloudKit private database with [`CKSyncEngine`](https://developer.apple.com/videos/play/wwdc2023/10188/) (iOS 17 / macOS 14+). Apple recommends it whenever you're not using `NSPersistentCloudKitContainer`. It handles scheduling, push notifications, batching and retries; we supply records and merge logic.
- Split of work:
  - Rust: `pending_changes() -> [RecordChange]`, `apply_remote(changes)`, `mark_sent(ids)`, conflict resolution (last-writer-wins per field using the hybrid clock, set-union for links/tags).
  - Swift: owns the `CKSyncEngine`, converts `RecordChange` ↔ `CKRecord`, persists the engine's state serialization (store it via Rust in SQLite).
- Rust CloudKit bindings exist (`objc2-cloud-kit`, `cloudkit` crate) but are macOS-oriented and add risk; doing CloudKit in Swift is simpler.
- Large ink drawings: store as `CKAsset` if above ~100 KB.
- Later option if we ever leave Apple: replace CloudKit with our own server or a CRDT sync (e.g. Automerge), since the change log already lives in Rust.

## 6. Handwriting and drawing

- **PencilKit** (`PKCanvasView`, `PKToolPicker`, `PKDrawing`) works with Apple Pencil on iPad and with finger on iPhone (`drawingPolicy = .anyInput`). On macOS, PencilKit supports displaying drawings; drawing input is mainly via trackpad and is limited, so on Mac focus on highlights and typed notes.
- Overlay pattern: implement `PDFPageOverlayViewProvider` on `PDFView`, return one `PKCanvasView` per visible page, save its `PKDrawing.dataRepresentation()` into an `ink` annotation for that page ([WWDC22 "What's new in PDFKit"](https://developer.apple.com/videos/play/wwdc2022/10089/)). Set `pdfView.isInMarkupMode = true` while drawing.
- Known risk: developer reports of overlay canvases not receiving touches and zoom/scroll crashes on iOS 26 ([forum](https://developer.apple.com/forums/thread/837282)). Spike this first on a real iPhone.
- **PaperKit** (iOS/macOS 26+, [docs](https://developer.apple.com/documentation/paperkit)): the framework behind system markup in Notes, Preview and QuickLook, with `PaperMarkup` and `PaperMarkupViewController`, opening up further in 27. Worth evaluating as a richer replacement (shapes, text boxes, stickers) once it settles.
- **Handwriting to text:** Apple's Scribble turns Pencil handwriting into text in any text field on iPad for free. For recognizing ink inside drawings, use Vision `VNRecognizeTextRequest` on a rendered image of the drawing, then index the result.

## 7. Search and indexing

- **SQLite FTS5** for both book text and the user's notes/questions/concepts: one `page_text` FTS table (document id, page index, text) and one `notes_fts` table. BM25 ranking and `snippet()`/`highlight()` built in. No extra dependency, and FTS5 comes with the bundled SQLite.
- Index book text lazily in the background the first time a book is opened (Swift extracts page strings from PDFKit, Rust inserts in batches).
- Scanned PDFs with no text layer: run Vision OCR per page, store the text and its bounding boxes so search hits can still be highlighted.
- **Tantivy** (Rust, Lucene-like) is overkill for a personal library and harder to ship on iOS; revisit only if FTS5 ranking isn't good enough.
- Later: semantic search over concepts and questions with on-device embeddings (Apple's NaturalLanguage `NLEmbedding` or the Foundation Models framework), stored as vectors in SQLite.
- Spotlight: donate questions and concepts with `CSSearchableIndex` so they show up in system search.

## 8. Suggested project layout

```
Libri/
├── core/                    # Rust workspace
│   ├── libri-core/          # domain model, storage, search, sync change log
│   └── xtask/               # build-xcframework, regenerate bindings
├── LibriCoreKit/            # Swift package wrapping the XCFramework + generated Swift
├── App/                     # SwiftUI multiplatform Xcode project (macOS + iOS)
│   ├── Shared/
│   ├── macOS/
│   └── iOS/
└── docs/
    ├── adr/
    └── research.md
```

## 9. Phased roadmap

**Phase 0: Spikes (1 to 2 weeks)**
- Install Rust, build a hello-world UniFFI XCFramework and call it from a SwiftUI app on Mac, iPhone simulator and a real iPhone.
- PDFKit + PencilKit overlay spike on a real iPhone: draw, zoom, scroll, save and reload a drawing.
- Decide minimum OS (suggest macOS 15 / iOS 18, or 26 if we want PaperKit and Liquid Glass from day one).

**Phase 1: Reader MVP (local only)**
- Library view: import PDFs (file picker, drag and drop, share sheet), cover thumbnails, recent books.
- Reader: PDFKit view, page thumbnails sidebar, outline/TOC, remember last position, dark mode page inversion.
- Rust core with SQLite + migrations, Document table, reading position.

**Phase 2: Annotation**
- Highlights and underlines from text selection with colours; notes attached to highlights.
- Anchor model with quads + quote/prefix/suffix.
- Annotations sidebar listing everything in the book; tap to jump.
- Ink drawing on iPhone with PencilKit.

**Phase 3: Questions and concepts**
- "Ask a question" and "Add concept" from any selection; link to existing concepts.
- Questions list (open / answered), concept pages that show every passage and question linked to them.
- Markdown export per book.

**Phase 4: Search**
- FTS5 over book text and notes; global search across the library with snippets and jump-to-page.
- OCR for scanned pages.

**Phase 5: Sync**
- PDFs in iCloud Drive; study data through CKSyncEngine; conflict handling and tombstones; test with two devices offline then online.

**Phase 6: Study and polish**
- Spaced-repetition review of questions (FSRS).
- Export annotated PDF copy; Spotlight donation; Shortcuts/App Intents.
- Optional: on-device AI to suggest concepts or answer questions from the book (Foundation Models framework).

## 10. Open questions

- Minimum OS versions (affects PaperKit, CKSyncEngine, Liquid Glass styling).
- Is iPad a first-class target? It is almost free from the iOS target and is the best device for Pencil annotation.
- Should EPUB ever be supported? If yes, that argues for a Rust engine (MuPDF/pdfium won't cover EPUB well; MuPDF does but is AGPL) or a WebKit-based reader.
- Paid App Store app or personal tool? Affects licensing choices (MuPDF) and whether CloudKit's free tier is enough (it is for a personal app).

## Sources

- UniFFI Swift bindings: https://mozilla.github.io/uniffi-rs/latest/swift/overview.html
- UniFFI changelog: https://raw.githubusercontent.com/mozilla/uniffi-rs/main/CHANGELOG.md
- cargo-swift: https://github.com/antoniusnaumann/cargo-swift
- swift-bridge: https://github.com/chinedufn/swift-bridge
- pdfium-render: https://github.com/ajrcarey/pdfium-render
- WWDC22 What's new in PDFKit: https://developer.apple.com/videos/play/wwdc2022/10089/
- PencilKit overlay crash thread (iOS 26): https://developer.apple.com/forums/thread/837282
- PaperKit docs: https://developer.apple.com/documentation/paperkit
- WWDC25 Meet PaperKit: https://developer.apple.com/videos/play/wwdc2025/285/
- WWDC23 Sync to iCloud with CKSyncEngine: https://developer.apple.com/videos/play/wwdc2023/10188/
- SQLite FTS5: https://sqlite.org/fts5.html
