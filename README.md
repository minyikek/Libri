# Libri

<img src="Design/icon/libri-icon-1024.png" width="128" align="right" alt="Libri icon">

A native macOS and iPhone PDF reader for active study. Highlight in colour-coded categories (blue concept, yellow idea, red question), write notes and questions right next to the text, search everything, and get a Markdown notebook of each book. Built entirely in Swift (SwiftUI, PDFKit, GRDB/SQLite). Your PDFs are never modified.

## What works today (v0.1)

- **Library in the sidebar:** one window, with your books in the left sidebar. Add PDFs with the + button (⌘O), drag and drop onto the window, or "Open With ▸ Libri". The same file is only imported once. When a book is open, the sidebar also has a Contents tab.
- **Reader:** the book fills the window. The sidebar and the annotations panel start closed (the sidebar opens only when no book is chosen). Toggle them from the toolbar, the View menu, ⌃⌘S (sidebar), **N (your notes so far)** or **B (the book's notebook)**. N and B work while the page has focus; ⇧⌘N and ⇧⌘B work everywhere. Libri reopens the last book at your page.
- **One or two pages (Mac):** toolbar switch or ⌘1 / ⌘2. View ▸ Show Cover Separately pairs pages like a printed book. Remembered per book.
- **Colour = category:** select text, then tap a colour in the palette at the bottom, right-click ▸ Highlight as…, or press 1–9 on Mac.
  - 1 🟦 Concept · 2 🟨 Idea · 3 🟥 Question (needs clarification) · 4 🟪 Look back · 5 🟩 Key quote · 6 🩵 Example · 7 🟧 Pushback · 8 🩷 Connection · 9 ⬛ Action
  - Press 1–9 again right after highlighting (or after clicking a highlight) to switch its colour.
  - A note box pops up right next to the new highlight with the cursor in it: type and press Return, or Esc / leave it empty for a plain highlight. In the empty box, 1–9 still switch colour; once you've typed, use ⌥1–9. For red highlights, what you type becomes the question.
  - Click a highlight to reopen its note box. Turn the automatic note box off, or change colours and names, in Settings (⌘,).
- **Search everywhere:** ⌘F searches the open book, ⇧⌘F every book. One search covers the books' own text plus your highlights, notes and questions. Narrow it by colour (e.g. only red Questions), tag and chapter, and click a result to jump to the exact spot (book-text hits select the matched words). Book text is indexed in the background after import.
- **Tags:** type `#tag` anywhere in a note (e.g. "Ask in class #exam"), or edit tags in the Notes panel. Tags show in the Notes panel and the exported notebook.
- **Filters in the Notes panel:** filter your notes by text, colour, tag and chapter.
- **Reading comfort:** choose the page tone in the toolbar, View ▸ Page Tone (⌥⌘1–5), Settings, or press **T** while reading to cycle. **E-ink** (the default) is a neutral light grey like an e-ink reader; **Soft White** is almost white, slightly softened; **Sage** is a very faint green-grey; **Night** is a dim warm page with light sepia text; **Original** is the PDF as printed. **Matte paper texture** adds a fine grain that takes the glare off. Highlights keep their true colours on every tone. The PDF file itself is never changed.
- **Where your files are:** your PDFs live next to their notebooks, in `~/Documents/Libri Notebooks/Books` on Mac (on iPhone: Files ▸ On My iPhone ▸ Libri ▸ Notebooks ▸ Books), named "Title — Author.pdf". If your Mac syncs Desktop & Documents with iCloud Drive, both the books and the Markdown notebooks open on your iPhone from iCloud Drive ▸ Documents ▸ Libri Notebooks. Don't rename or move the PDFs in Finder: Libri finds a book by its file name (if one goes missing, add the PDF again and its notes come back). Highlights and notes themselves are kept in Libri's database, not in the PDF.
- **Removing a book:** right-click it in the sidebar (or select it and press Delete) ▸ Remove from Library. You can keep its notes, in which case adding the same PDF again brings back every highlight and note, or delete the book and its notes together. Exported notebook files are never deleted.
- **Notebook:** the Notebook panel shows every annotation grouped by colour category with a summary on top. Export writes `Title — Author.md` to `~/Documents/Libri Notebooks` (on iPhone: Files ▸ On My iPhone ▸ Libri ▸ Notebooks). It is also exported automatically when you close a book. Page links (`libri://…`) open Libri at that spot.

## Build and run

Requires Xcode 27 (macOS 15+ / iOS 18+ deployment targets) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
xcodegen generate        # regenerate Libri.xcodeproj after editing project.yml
open Libri.xcodeproj     # run the "Libri" scheme on My Mac or an iPhone simulator
```

Tests:

```bash
(cd LibriKit && swift test)                                   # model, database, notebook renderer
xcodebuild -scheme Libri -destination 'platform=macOS' test   # reader: highlighting, layouts, export
```

To run on a real iPhone, set your Apple ID team under Signing & Capabilities (and change the bundle identifier in `project.yml` if Xcode says it is taken).

## Layout

- `LibriKit/`: Swift package with the data model, GRDB database and Markdown notebook renderer (no UI).
- `App/Shared/`: the SwiftUI app for macOS and iOS.
- `AppTests/`: reader tests run inside the app.
- `docs/`: decisions and research.

## Docs

- Architecture: [docs/adr/0002-swift-only.md](docs/adr/0002-swift-only.md) (supersedes [0001](docs/adr/0001-architecture.md))
- Markdown notebook export and summary: [docs/adr/0003-book-notebook-export.md](docs/adr/0003-book-notebook-export.md)
- Research and roadmap: [docs/research.md](docs/research.md)

## License

[MIT](LICENSE)
