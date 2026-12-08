# Libri research: how to build it

Research notes behind [ADR 0002](adr/0002-swift-only.md) (all-Swift) and [ADR 0003](adr/0003-book-notebook-export.md) (Markdown notebook export). Written 2026-12-08; check the linked sources again before relying on version numbers.

Goal: a native macOS and iPhone PDF reader where you can highlight, draw and comment on pages, and write **questions** and **concepts** tied to passages, then find and review them later on any device.

Stack at a glance: **SwiftUI** · **PDFKit** · **PencilKit** · **GRDB/SQLite + FTS5** · **CloudKit (`CKSyncEngine`)** · iCloud Drive for the PDF files.

---

## 1. PDF rendering

| Option | Pros | Cons |
|---|---|---|
| **PDFKit** (Apple) | Built in on macOS and iOS; text selection, search highlights, accessibility, smooth zoom/scroll, thumbnails, outline, annotation objects, `PDFPageOverlayViewProvider` for per-page overlays | Rendering quirks vary by OS release; recent forum reports of PencilKit-overlay bugs on iOS 26 and annotation regressions on 27 |
| Third-party SDK (e.g. Nutrient/PSPDFKit) | Very polished annotation UI out of the box | Expensive commercial licence; less control over the study model |

**Use PDFKit.** Host `PDFView` in SwiftUI with `NSViewRepresentable` / `UIViewRepresentable`. Get page text with `PDFPage.string`, selections with `PDFSelection` (its `selectionsByLine()` and `bounds(for:)` give the rectangles to store), and the table of contents from `PDFDocument.outlineRoot`.

### Reader layout: the book comes first

The page is the main focus. **Sidebars are closed by default** every time a book opens; you open them when you need them.

- **Mac:** `NavigationSplitView` with `columnVisibility` starting at `.detailOnly`, so the library/outline sidebar is hidden. The annotations and notebook panel on the right is a SwiftUI `.inspector(isPresented:)` that starts `false`. Standard shortcuts: ⌃⌘S toggles the left sidebar, ⌥⌘I (or ⌥⌘0) the right panel, both also in the View menu and as toolbar buttons.
- Opening a panel is a temporary choice: it is not saved per book, so the next book opens clean. A Settings option ("Remember sidebar state") can change that for people who prefer it.
- The toolbar stays minimal (back to library, page layout, search, sidebar toggles). In full screen the toolbar auto-hides (`.windowToolbarFullScreenVisibility(.onHover)` on macOS 15+), leaving only the page.
- **iPhone:** the PDF fills the screen; tapping the page shows or hides the top and bottom bars. Outline, annotations and notebook open as sheets (`.sheet` with `.presentationDetents([.medium, .large])`), never side panels.
- **iPad:** same as Mac, with sidebars hidden by default (`NavigationSplitView` in `.detailOnly`).
- Search results and jump-to-annotation should not force a sidebar open; they move the page and show a brief highlight.

### Page layout: one page or two pages (Mac)

On macOS the reader can switch between **single page** and **two pages side by side** (a book spread).

- PDFKit does this natively with `PDFView.displayMode`: `.singlePageContinuous` (one page, scrolling) and `.twoUpContinuous` (two pages, scrolling). The non-continuous variants `.singlePage` / `.twoUp` give page-at-a-time flipping, so the setting is really two choices: **pages per view** (1 or 2) and **scrolling vs paged**.
- **Cover handling:** set `PDFView.displaysAsBook = true` in two-page mode so page 1 (the cover) sits alone on the right and later spreads pair even/odd pages like a printed book (2–3, 4–5…). Offer "Show cover separately" as a toggle, since some PDFs (slide decks, scanned spreads) look wrong with it on.
- Keep `autoScales = true` so the spread fits the window; set `displaysPageBreaks = true` and a small `pageBreakMargins` gap between pages.
- **Controls:** a segmented toolbar control (single / two-page icons), View menu items "Single Page" and "Two Pages" with keyboard shortcuts (⌘1 / ⌘2, avoiding ⌘+/⌘− used for zoom), and a "Show cover separately" menu item. Wire them as SwiftUI `.commands` so they show in the menu bar.
- **Remembered per book:** store `pagesPerView`, `isContinuous` and `displaysAsBook` on the Document (a textbook may suit two-up, a paper single). New books use a global default from Settings.
- Preserve position when switching: read `pdfView.currentPage` before changing `displayMode`, then `go(to:)` it afterwards, since PDFKit can jump otherwise.
- Annotation overlays and highlights keep working in two-up mode because `PDFPageOverlayViewProvider` and quads are per page; test selection across the gap between the two pages.
- iPhone stays single page. iPad in landscape could offer the same toggle later at almost no cost, since it's the same `PDFView` API.

## 2. App structure

- One multiplatform Xcode project (macOS + iOS targets; iPad comes with iOS).
- A local Swift package **`LibriKit`** holding the domain model, database, search and sync logic, with no UI imports, so it is tested with `swift test`.
- SwiftUI views observe the database through GRDB's `ValueObservation` (or SQLiteData's `@FetchAll`/`@FetchOne` property wrappers), using Swift 6 strict concurrency.

```
Libri/
├── App/                 # SwiftUI multiplatform Xcode project
│   ├── Shared/          # reader, library, sidebars, question/concept views
│   ├── macOS/
│   └── iOS/
├── LibriKit/            # Swift package: model, GRDB database, FTS5 search, sync
│   ├── Sources/LibriKit/
│   └── Tests/LibriKitTests/
└── docs/
    ├── adr/
    └── research.md
```

## 3. Annotation and study data model

Core entities (Swift structs, SQLite tables):

- **Document**: id (UUID), content hash (SHA-256 of the file), title, author, page count, file location (iCloud container path or security-scoped bookmark), added/opened timestamps, last reading position, layout preference (`pagesPerView` 1 or 2, `isContinuous`, `displaysAsBook`).
- **Anchor**: where something points in a document. Stores
  - `pageIndex`
  - `quads` (selection rectangles in PDF page space, not screen space)
  - `quote` (exact selected text) plus `prefix`/`suffix` (≈32 chars either side)
  - optional character range in the extracted page text

  This mirrors the W3C Web Annotation "TextQuoteSelector + position" idea, so anchors can be re-found if the user opens a different edition or a re-OCR'd file.
- **Category**: id, name, colour swatch + hex (blue = Concept, yellow = Idea, red = Question by default; user-changeable, one colour per category), sort order, `builtInKind` (concept, idea, question, look back, key quote, example, pushback, connection, action, highlight) or null for user-made ones, hidden flag. See [ADR 0003](adr/0003-book-notebook-export.md).
- **Annotation**: id, document id, anchor, kind (`highlight`, `underline`, `note`, `ink`), **category id** (defaults to Highlight), colour, body text, ink data (`PKDrawing.dataRepresentation()`), optional `revisitBy` + `reason` (look backs), `isDone` (actions), `linkedConceptId` (examples), created/updated/deleted.
- **Question**: id, text, answer (optional), status (`open`, `answered`), anchors (one or many), linked concepts.
- **Concept**: id, name, definition, aliases; many-to-many with anchors, questions and other concepts (a small personal knowledge graph).
- **Tag** and join tables.
- **BookSummary**: document id, input hash, overview, key ideas, per-chapter lines, generated-at, `isEdited`. Cache for the notebook's summary section.
- **Review state** (later): spaced-repetition fields on questions (e.g. FSRS: stability, difficulty, due date).

Rules:

- UUID primary keys (required for CloudKit sync; no auto-increment ids), `updatedAt`, and soft deletes until sync confirms them.
- Keep user data in our database, **not** inside the PDF. Offer "Export annotated PDF" that writes standard `PDFAnnotation`s into a copy, so the original file stays untouched and sync stays small.

## 4. Storage

| Option | Full-text search | Sync | Control | Notes |
|---|---|---|---|---|
| **GRDB** (SQLite) | FTS5 built in | Bring your own, or SQLiteData | Full SQL, migrations, observation | Mature, widely used |
| **SQLiteData** (Point-Free, on GRDB) | FTS5 via GRDB | `CKSyncEngine`-based CloudKit sync and sharing built in | High | 1.0 released 2025, MIT, iOS 17+; conflict-resolution customization still evolving in 2026 |
| **SwiftData** | None (only `#Predicate` string matching) | Automatic via CloudKit | Low | CloudKit schema rules (no unique constraints, optional relationships); reports of stalled initial syncs |

**Recommendation:** GRDB, and try SQLiteData on top of it for sync. FTS5 search over book text is central to Libri, which rules out SwiftData as the main store.

- Migrations with GRDB's `DatabaseMigrator`.
- WAL mode via `DatabasePool` so reads don't block writes.
- Database in Application Support; PDFs in the iCloud Drive ubiquity container.

## 5. Sync: iCloud / CloudKit

- **PDF files:** iCloud Drive app container (`NSFileCoordinator`, `NSMetadataQuery` to see download state). Identify books by content hash so the same book on two devices matches even if the filenames differ.
- **Study data:** CloudKit private database with [`CKSyncEngine`](https://developer.apple.com/videos/play/wwdc2023/10188/) (iOS 17 / macOS 14+). Apple recommends it whenever you're not using `NSPersistentCloudKitContainer`. It handles scheduling, push notifications, batching and retries; the app supplies records and merge logic.
- **Path A: SQLiteData.** Configure its `SyncEngine` at launch with the tables to sync; it maps rows to `CKRecord`s. Least code; check that its conflict handling (field-level last-writer-wins today) is acceptable for notes.
- **Path B: own layer.** Track changed rows in a `pendingChanges` table, implement `CKSyncEngineDelegate` (`handleEvent`, `nextRecordZoneChangeBatch`), convert rows ↔ `CKRecord`, save the engine's `stateSerialization` in the database. Merge rule: last-writer-wins per field by `updatedAt`, set-union for tags and links.
- Large ink drawings: store as `CKAsset` if above ~100 KB.
- Test with two devices: edit offline on both, reconnect, delete on one while editing on the other.

## 6. Handwriting and drawing

- **PencilKit** (`PKCanvasView`, `PKToolPicker`, `PKDrawing`) works with Apple Pencil on iPad and with a finger on iPhone (`drawingPolicy = .anyInput`). On macOS, drawing input is limited, so the Mac experience should focus on highlights and typed notes.
- Overlay pattern: set `pdfView.pageOverlayViewProvider`, return one `PKCanvasView` per visible page from `pdfView(_:overlayViewFor:)`, save its drawing into an `ink` annotation for that page in `pdfView(_:willEndDisplayingOverlayView:for:)` ([WWDC22 "What's new in PDFKit"](https://developer.apple.com/videos/play/wwdc2022/10089/)). Set `pdfView.isInMarkupMode = true` while drawing.
- Known risk: developer reports of overlay canvases not receiving touches and zoom/scroll crashes on iOS 26 ([forum](https://developer.apple.com/forums/thread/837282)). Spike this first on a real iPhone.
- **PaperKit** (iOS/macOS 26+, [docs](https://developer.apple.com/documentation/paperkit)): the framework behind system markup in Notes, Preview and QuickLook, with `PaperMarkup` and `PaperMarkupViewController`, opening up further in 27. Worth evaluating as a richer replacement (shapes, text boxes) once it settles.
- **Handwriting to text:** Scribble turns Pencil handwriting into text in any text field on iPad for free. For text inside drawings, run Vision `RecognizeTextRequest` on a rendered image of the drawing and index the result.

## 7. Search and indexing

- **SQLite FTS5** through GRDB for both book text and the user's notes, questions and concepts: a `pageText` FTS table (document id, page index, text) and a `notesFTS` table. BM25 ranking and `snippet()`/`highlight()` built in.
- Index book text in the background the first time a book is opened (a Swift actor walks the pages with PDFKit and inserts in batches).
- Scanned PDFs with no text layer: run Vision OCR per page and store text plus bounding boxes so hits can be highlighted on the page.
- Spotlight: donate questions and concepts with Core Spotlight (`CSSearchableIndex`) so they appear in system search.
- Later: semantic search over concepts and questions with on-device embeddings (NaturalLanguage `NLEmbedding`, or the Foundation Models framework), stored as vectors in SQLite.

## 8. Notebook export and book summary

Full decision in [ADR 0003](adr/0003-book-notebook-export.md). In short:

- One Markdown file per book (`Libri/Notebooks/<Title> — <Author>.md` in iCloud Drive): YAML front matter, a **Summary** section, then one section per category (Concepts, Ideas, Questions, Look backs, Key quotes, Examples, Pushback, Connections, Actions, Highlights, Sketches), entries in reading order, each with a `libri://` deep link and the printed page label.
- The database is the source of truth; the file is regenerated (on leaving a book, or on demand) and never parsed back.
- Generation lives in `LibriKit` as a pure function `NotebookRenderer.render(book, annotations, summary) -> String`, easy to snapshot-test.
- Summary = an always-present **extracted overview** (counts, top concepts, open questions, upcoming look backs) plus an optional **on-device written summary** from the Foundation Models framework.
  - The on-device model has about 4,096 tokens of context shared by input and output, so it summarises **your annotations, chapter by chapter, then the chapter summaries** (map, then reduce), using `tokenCount(for:)` to split and `@Generable` structs for structured output.
  - Check `SystemLanguageModel.default.availability`; without Apple Intelligence the notebook simply has no written summary. Nothing is sent off the device.
- Page labels come from `PDFPage.label`; chapter headings from `PDFDocument.outlineRoot` (find the outline item whose destination page is at or before the annotation's page).
- Register the `libri` URL scheme and handle it with `.onOpenURL` to open the book at the annotation.

## 9. Phased roadmap

**Phase 0: Spikes (about 1 week)**
- New multiplatform SwiftUI project plus `LibriKit` package; open a PDF on Mac and iPhone.
- PDFKit + PencilKit overlay spike on a real iPhone: draw, zoom, scroll, save and reload a drawing.
- Choose minimum OS (suggest iOS 18 / macOS 15, or 26 to get PaperKit and Liquid Glass from day one).

**Phase 1: Reader MVP (local only)**
- Library: import PDFs (file picker, drag and drop, share sheet), cover thumbnails, recent books.
- Reader: PDFKit view, thumbnail sidebar, outline/TOC, remember last position, dark-mode page inversion.
- Book-first layout: sidebars and inspector closed by default on every platform; toggles in toolbar and View menu.
- Mac: single-page / two-page switch (toolbar + View menu, ⌘1 / ⌘2), cover-alone option, remembered per book.
- GRDB database with migrations, Document table, reading position.

**Phase 2: Annotation**
- Highlights and underlines from text selection with colours; notes attached to highlights.
- Anchor model with quads + quote/prefix/suffix.
- Annotations sidebar listing everything in the book; tap to jump.
- Ink drawing with PencilKit.

**Phase 3: Questions and concepts**
- Category model with colour-coded highlights: blue Concept, yellow Idea, red Question (needs clarification), plus the other categories; coloured-dot picker on the selection menu, 1 to 9 shortcuts on Mac; colours customisable in Settings.
- "Ask a question", "Add concept", "Look back" and the other categories from any selection; link to existing concepts.
- Questions list (open / answered), concept pages showing every passage and question linked to them, upcoming look backs.
- **Notebook export:** per-book Markdown grouped by category with deep links and the extracted overview, auto-written to `Libri/Notebooks/`, plus an in-app Notebook tab.

**Phase 4: Search**
- FTS5 over book text and notes; library-wide search with snippets and jump-to-page.
- OCR for scanned pages.

**Phase 5: Sync**
- PDFs in iCloud Drive; study data through `CKSyncEngine` (SQLiteData or own layer); conflict and deletion handling; two-device testing.

**Phase 6: Study and polish**
- Spaced-repetition review of questions (FSRS).
- Export annotated PDF copy; Spotlight donation; Shortcuts/App Intents.
- **Written book summary** in the notebook via Foundation Models (chapter map-reduce over annotations, cached, editable).
- Optional: on-device AI to suggest a category or concept for a new highlight, or quiz you from your questions.

## 10. Open questions

- Minimum OS versions (affects PaperKit, Liquid Glass styling, SQLiteData's iOS 17 floor).
- Is iPad a first-class target? It's almost free from the iOS target and the best device for Pencil annotation.
- Should iPad in landscape also get the two-page option?
- EPUB support ever? That would need a WebKit-based reader alongside PDFKit.
- Should the notebook keep a "My notes" block you write in the Markdown file itself (preserved between markers on re-export)?
- Should look backs send reminders (local notifications on the revisit date)?
- App Store release or personal tool? Affects polish, onboarding and privacy-manifest work.

## Sources

- WWDC22 What's new in PDFKit: https://developer.apple.com/videos/play/wwdc2022/10089/
- PencilKit overlay crash thread (iOS 26): https://developer.apple.com/forums/thread/837282
- PaperKit docs: https://developer.apple.com/documentation/paperkit
- WWDC25 Meet PaperKit: https://developer.apple.com/videos/play/wwdc2025/285/
- WWDC23 Sync to iCloud with CKSyncEngine: https://developer.apple.com/videos/play/wwdc2023/10188/
- SQLiteData 1.0 announcement: https://forums.swift.org/t/sqlitedata-1-0-an-alternative-to-swiftdata-with-cloudkit-sync-and-sharing/82211
- SQLiteData conflict-resolution work: https://github.com/structuredpath/sqlite-data-conflict-resolution
- SwiftData CloudKit syncing docs: https://developer.apple.com/documentation/swiftdata/syncing-model-data-across-a-persons-devices
- SwiftData + CKSyncEngine forum thread: https://developer.apple.com/forums/thread/770450
- SQLite FTS5: https://sqlite.org/fts5.html
- Foundation Models context window (TN3193): https://developer.apple.com/documentation/technotes/tn3193-managing-the-on-device-foundation-model-s-context-window
- Foundation Models docs: https://developer.apple.com/documentation/foundationmodels
