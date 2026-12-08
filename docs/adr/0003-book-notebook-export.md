# ADR 0003: Per-book Markdown notebook with categories and summary

- **Status:** Accepted
- **Date:** 2026-12-08 (revised same day: colour per category)
- **Deciders:** Minyi Kek
- **Builds on:** [ADR 0002](0002-swift-only.md)

## Context

Annotations are only useful later if you can find and reread them without reopening the PDF and paging through. Minyi wants:

1. Every annotation in a book compiled into **one Markdown file**, grouped by category: **concepts**, **questions**, **look backs**, and other useful categories.
2. A **summary of the book** built from that material, so the Markdown works as a reference you can turn to instead of the book.

We have to decide the category model, the file format, where the files live, how they stay current, and how the summary is produced.

## Decision

### 1. Categories

Every annotation has exactly one **category**, and **every category has its own highlight colour**, so the colour on the page tells you what a mark means without opening it. Choosing a colour *is* choosing the category, and vice versa.

The three core colours come from Minyi's own reading habit:

- 🟦 **Blue = Concept**
- 🟨 **Yellow = Idea** (a possible idea, takeaway or "aha")
- 🟥 **Red = Question**: needs further clarification or understanding

Libri ships with these built-in categories. Users can change any colour, rename, hide or reorder categories, and add their own (each new category picks an unused colour).

| Colour | Category | Use it for | Extra fields |
|---|---|---|---|
| 🟦 Blue | **Concept** | An idea, term or model the book introduces | name, definition in your own words, aliases, links to other concepts |
| 🟨 Yellow | **Idea** | A possible idea, your own takeaway or "aha" | (none) |
| 🟥 Red | **Question** | Something that needs further clarification or understanding, or that you doubt | question text (optional), status (`open` / `answered`), answer |
| 🟪 Purple | **Look back** | A passage to revisit: reread later, check after finishing, or come back to when relevant | optional "revisit by" date, reason |
| 🟩 Green | **Key quote** | A passage worth keeping word for word | (none: the quote is the anchor text) |
| 🩵 Teal | **Example** | A case, story or worked example that illustrates a concept | linked concept |
| 🟧 Orange | **Pushback** | Where you disagree or the argument looks weak | (none) |
| 🩷 Pink | **Connection** | Link to another book, concept, or your own experience | target book/concept (optional) |
| ⬛ Gray (underline) | **Action** | Something to do or try because of this book | done flag |

A plain highlight with no category is stored as **Highlight** (light gray) and appears in its own section, so nothing is lost if you highlight fast and categorise later. Changing a highlight's colour moves it to that colour's category.

A red highlight with no typed question still counts: it appears under Questions as "Needs clarification" with the passage quoted, and turns into a proper question once you add text.

**Colour rules:**

- One colour per category, one category per colour; the colour picker warns if you pick a colour already in use.
- Colours are stored as a named swatch (`blue`, `yellow`…) plus a hex value, and drawn at about 35% opacity with a matching underline so they read in both light and dark mode. Each category also has a small glyph in the margin marker and sidebar, so colour-blind readers can tell them apart.
- Changing a category's colour recolours all its existing highlights.
- In an exported annotated PDF, the highlight colour is written into the `PDFAnnotation` so other readers show the same colours.

Model changes:

- `Category` table (id, name, colour swatch + hex, glyph, sort order, `builtInKind` or null for custom ones, hidden flag).
- `Annotation.categoryId` (required; defaults to Highlight).
- Concept and Question stay their own tables (they can link to many passages), and their linked anchors are what put them in the notebook. Look back, Action and the others are annotations with a few optional columns (`revisitBy`, `reason`, `isDone`, `linkedConceptId`).
- The highlight colour is read from the category, not stored on the annotation, so recolouring a category updates every mark.
- **Selection menu:** select text and a row of coloured dots appears (blue, yellow, red first, then the rest). One tap highlights and categorises. On Mac, keys 1 to 9 apply categories in that order (1 = Concept, 2 = Idea, 3 = Question).

### 2. Notebook format

One Markdown file per book, **CommonMark + YAML front matter**, readable in any Markdown app (Obsidian, Bear, iA Writer, GitHub) and in Libri itself.

```markdown
---
title: "Thinking in Systems"
author: "Donella H. Meadows"
libri_id: 0193f2c4-...-7a1e
source_hash: sha256:9b1c...
exported: 2026-12-08T15:02:00+08:00
annotations: 87
---

# Thinking in Systems — Notebook

## Summary
> Generated on-device from your 87 annotations on 2026-12-08. Edit in Libri, not here.

One-paragraph overview, then 3 to 7 key ideas as bullets.

### Chapter by chapter
- **1. The Basics** — ...
- **2. A Brief Visit to the Systems Zoo** — ...

## 🟦 Concepts
### Stock
A store of something that changes over time through flows.
- “A stock is the memory of the history of changing flows…” — [p. 18](libri://open?book=0193f2c4…&page=18&a=…)
- Related: [[Flow]], [[Feedback loop]]

## 🟨 Ideas
- Delays are why "fixes" overshoot; apply to hiring plans. — [p. 54](libri://…)

## 🟥 Questions
### Needs clarification
- “…the system adjusts to the goal, not the measured state…” — [p. 61](libri://…)
### Open
- [ ] Why does a balancing loop with delay overshoot? — [p. 52](libri://…)
### Answered
- [x] What makes a loop "reinforcing"? — Each change amplifies itself. — [p. 31](libri://…)

## 🟪 Look backs
- Revisit after chapter 5: the bathtub diagram — [p. 20](libri://…) · revisit by 2026-12-20

## 🟩 Key quotes
> “You think that because you understand ‘one’ you must therefore understand ‘two’…” — [p. 12](libri://…)

## 🩵 Examples
## 🟧 Pushback
## 🩷 Connections
## Actions
- [ ] Map our team's on-call system as stocks and flows

## Highlights
## Sketches
- Ink on p. 44, 45 (open in Libri)
```

Rules:

- Sections follow the category sort order (Concepts, Ideas, Questions first by default), headed with the category's colour emoji so the file mirrors the colours on the page. Custom categories get their own section with the nearest colour emoji.
- Within each category, entries are in **reading order** (page, then position), with the chapter title from the PDF outline as a sub-heading when the category has more than about 10 entries.
- Every entry ends with a **deep link** (`libri://open?book=<id>&page=<n>&a=<annotationId>`) that opens Libri at that exact spot. Page numbers use the PDF's page labels when present (so "p. xii" and "p. 18" match the printed book).
- Concepts render as `### Name` sections and mentions as `[[Name]]` wiki links, which Obsidian and similar apps resolve if you keep the files in a vault.
- Empty categories are left out.
- Ink drawings are listed by page only (no image export in v1).

### 3. Where the files live

- The **database is the source of truth**. Notebook files are generated output; Libri never parses them back. Edits you make inside the `.md` file are overwritten on the next export, and the Summary section says so.
- Files are written to a visible **`Libri/Notebooks/`** folder in iCloud Drive (the app's ubiquity container `Documents` folder, published with `NSUbiquitousContainerIsDocumentScopePublic`), so they show up in Files and Finder on every device and sync with the PDFs. Name: `<Title> — <Author>.md`.
- Settings: auto-export on/off (default on), choose another folder (security-scoped bookmark, e.g. an Obsidian vault), include/exclude categories.
- **When it's written:** after you close a book or leave the reader, if anything changed since the last export (debounced), plus an "Export notebook" button and Share sheet item for one-off copies.
- In the app, a **Notebook tab** per book renders the same Markdown (SwiftUI `Text` with `AttributedString(markdown:)` for simple cases, or a lightweight Markdown view), so you don't have to leave Libri to read it.

### 4. Summary: extracted first, AI optional

The summary is built in two layers:

1. **Extracted overview (always, deterministic):** counts by category, the concepts with the most linked passages, open questions, upcoming look backs, and per chapter the first key quote and insight. No AI, works on every device and OS, and is exact.
2. **Written summary (optional, on-device AI):** Apple's **Foundation Models** framework (`LanguageModelSession`) writes an overview paragraph, 3 to 7 key ideas, and a one-line summary per chapter.
   - **Input is your annotations, not the whole book.** The on-device model's context is about 4,096 tokens shared between input and output, far too small for a book, and summarising what you marked keeps it about your reading.
   - **Map, then reduce:** summarise each chapter's annotations in its own session (splitting further if `tokenCount(for:)` says it won't fit), then summarise the chapter summaries. Use `@Generable` structs (`BookSummary { overview, keyIdeas[], chapters[] }`) so output is structured, not free text to parse.
   - Results are cached in a `BookSummary` table keyed by a hash of the inputs, and regenerated only when annotations change and you tap "Update summary" (or on export if auto-update is on).
   - Clearly labelled as generated, with the date. You can edit the summary in Libri; an edited summary is kept and flagged "edited" until you choose to regenerate it.
   - If Apple Intelligence isn't available (older device, turned off, unsupported language, `SystemLanguageModel.default.availability != .available`), the notebook just has the extracted overview. No cloud LLM in v1, so book content and notes never leave the device.

## Consequences

Good:

- One portable, plain-text file per book that outlives the app and works with other note tools.
- Categories make annotation intent explicit, which also improves search, review and filters in the app.
- Summaries respect privacy (on-device only) and degrade gracefully.

Costs and risks:

- Picking a category for each mark adds a step. Mitigation: colour *is* the category, so it's one tap on a coloured dot (or keys 1 to 9 on Mac), and "Highlight" as the no-decision default that can be recategorised later.
- Overwriting edits made in the exported file may surprise people. The front matter and summary note say so, and a later version could add a "My notes" section Libri preserves between the markers.
- On-device model quality and limits change with OS releases; prompts need retesting each year.
- `libri://` links only work where Libri is installed; elsewhere the page number is still readable.

## Alternatives considered

- **Tags instead of one category per annotation.** More flexible, but a notebook grouped by tags would list the same passage several times. Tags remain available for filtering; category decides the section.
- **Two files per book (notebook + summary).** Simpler to regenerate separately, but harder to refer to. One file with the summary on top is what you'd open.
- **Two-way sync with the Markdown file.** Lets you edit in Obsidian and see it in Libri, but needs a parser, conflict handling and stable ids in the text. Deferred.
- **Cloud LLM (Private Cloud Compute or a third-party API) for whole-book summaries.** Better summaries of unannotated text, but costs, privacy and network dependence. Revisit later as an opt-in.
