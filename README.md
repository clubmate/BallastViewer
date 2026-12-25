<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="128" alt="BallastViewer icon">
</p>

<h1 align="center">BallastViewer</h1>

<p align="center">
  Fast photo culling &amp; keywording for macOS — and it will <strong>never, ever touch your pixels</strong>.
</p>

<p align="center">
  <a href="https://github.com/clubmate/BallastViewer/releases/latest"><img src="https://img.shields.io/github/v/release/clubmate/BallastViewer?label=release" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-blue" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-6-orange" alt="Swift 6">
  <img src="https://img.shields.io/badge/UI-SwiftUI-purple" alt="SwiftUI">
</p>

---

BallastViewer is a keyboard-first tool for the unglamorous part of photography: going through thousands of shots, rating them, keywording them, and throwing the ballast overboard. It is built for speed on large libraries (50,000+ photos), stores everything in a plain SQLite file next to your images, and writes ratings and keywords into your files in Lightroom's metadata format — so nothing is ever locked in.

## Features

### Culling

- **Grid and single view** with instant switching, zoomable thumbnails, and full-resolution single view — double-click a photo to enter it, click its left or right half to step to the previous or next photo, double-click to return to the grid. The single view's footer always names the active filter — the selected collection, star row, or keyword, plus any search — so you never wonder why photos are hidden.
- **Hold to magnify:** press and hold the mouse button on a photo in single view (or in the Picker) to see that spot in the middle at twice the size (1.5× to 4×, Settings ▸ Appearance); move the mouse to look around, let go to return.
- **Whole-photo grid:** a third view mode next to grid and single view keeps the same grid but shows every photo whole inside its cell instead of cropped to a square — landscape and portrait photos equally large, nothing cut off.
- **Canvas:** Library ▸ Canvas opens a board where you lay photos out freely on a white or black surface — as many named canvases as you like, kept in the library. A button at the bottom of the right panel puts the current photo on the canvas you opened last. Drag photos around, pull a corner to make them larger or smaller (always in proportion, never cropped), stack them, and pan and zoom the surface without limits, in full screen if you like; double-click a photo to jump back to it in the library. Everything saves itself, ⌘Z undoes, and the photos themselves are never touched.
- **Backups:** Settings ▸ Backup shows how much space the library needs (photo files plus database), and takes any number of destinations — a drive (USB disk, stick, network share) or a server reached with rsync over ssh (password asked per run, never stored). A backup is a plain copy: every photo file lands under `BallastViewerBackup/<folder name>/…` on the destination with the library file next to it, unchanged files are skipped, nothing is ever deleted there. Run it from Library ▸ Back Up Now, the settings tab, or the BACKUP notice the sidebar shows once the last backup is older than the reminder interval (30 days by default). Restoring is opening the backed-up library; if the photos moved, Relink Folder… in Settings ▸ Libraries points a folder at its new place without re-importing.
- **Drag photos out of the grid:** drag the selected photos onto the Desktop, a Finder folder or another app and the files are copied there. The originals stay where they are — BallastViewer never moves them.
- **Ratings 0–5**, applied to the whole selection at once; batches are one undo step. ⌘A selects every visible photo.
- **The neighbour rule:** rating a photo inside a filtered view advances to its neighbour instead of jumping to the top — cull forward without ever touching the mouse.
- **Stable random order:** a Random sort that keeps its order while you work, so rating a photo never reshuffles the list under your hands.
- **Instant rotation** via stored orientation — display-only, files untouched, no re-decode.
- **Search** matches keywords and filenames, on top of the active collection; space-separated terms combine with OR (`PARIS ROME`), and `LOCATION > ROME` stays one path term. Star chips beside the field add an exact-rating filter on top.
- **Keyboard-first:** every shortcut is remappable; `s` jumps into search, `k` into keyword entry, ⌘A selects all.
- **Panels out of the way:** drag a panel's edge to resize it, double-click the edge to hide it; ⌥⌘L or the View menu brings the left one back. Works the same in the Picker.
- **Full undo** for ratings, rotations, keyword changes, and even folder removal.

### Keywords

- **Hierarchical keyword tree** (`PEOPLE > ANNA`) with color-coded keyword groups.
- **Keyword chips** on the selection: type a bare name and it resolves to the full path in your vocabulary; renaming a node updates every photo instantly. Same-named keywords under different parents are distinct — the dropdown's "Create" row makes a new one even when a namesake exists elsewhere.
- **Recent keywords:** the ten keywords you assigned last sit in the inspector, in alphabetical order, each with a ✓ that puts it on the whole selection — tag hundreds of photos without typing the same words again. View ▸ Hide Recent Keywords takes the block away.
- **Keyword browser** in the inspector: the whole hierarchy with per-keyword photo counts; click any keyword to filter the library by it (descendants included). View ▸ Hide Keyword Browser takes it out of the panel when you do not need it.
- **Reorganize imported hierarchies:** move a nested keyword to the top level of any group, or move any keyword under another keyword (pick the new parent from a searchable list) — subtree included, and a same-named keyword at the destination absorbs it (photo assignments merge).
- **Merge on rename:** renaming a keyword to a name that already exists next to it offers to merge the two — photo assignments combine, sub-keywords fold in.
- **Keyboard and MIDI shortcuts** for your most-used keywords.
- **AI auto-tagging with a local vision-language model:** switch it on in Settings ▸ AI and an AI menu appears. Its window holds your *keyword questionnaires* — lists of questions about a photo whose answers map to your keywords ("How many people are the subject? one / two / three / group", "What is the gender of the main person? female / male / mixed", angle, age, lighting…) — and BallastViewer asks a vision-language model (Qwen3.5 or another Hugging Face MLX model of your choice, downloaded once, running entirely on your Mac) every question about every photo. Questions form a tree: a follow-up question hangs off one answer and is asked only after it ("female" → "Is she wearing a dress?" → "yes" → "What colour is the dress?"), drawn as nested cards with coloured guide lines so the branches stay readable. A question can be *open*: the model answers in its own words and the words become a keyword (optionally under a parent of your choice, whose existing children are offered as the preferred wording) — created on the spot as a pending suggestion, and removed again if you reject it and nothing else uses it. A question can also take *multiple choices*: the model ticks every answer that applies ("Which of these are visible? sky / water / trees / buildings") and each ticked answer assigns its keyword. Every question can allow "none" with one checkbox, and an answer can end the questionnaire ("no person" makes gender or age moot). Judgement follows the main subject, so a passer-by in the background does not make a portrait "mixed". Answers arrive as dashed pending chips in the inspector: accept ✓ to make the keyword real (then it flows into the file like any other), reject ✗ and that photo is never suggested that keyword again. Runs start from the AI menu (the selection) or by right-clicking a smart collection or ALL PHOTOS; a REVIEW KEYWORDS row appears in the sidebar while suggestions are waiting, so you can walk the queue photo by photo, and the menu can discard the whole queue — the emergency exit after a run you did not like (nothing is remembered as rejected, and it can be undone). Questionnaires live in the library (listed alphabetically), autosave as you type — a questionnaire that is not complete yet keeps its unsaved edits while you look at another one, marked in the list until it saves — and can be switched on and off per run (one for portraits, another for street scenes) — and so can every single question inside a questionnaire: a switched-off question stays where it is, with its answers and keyword mappings, but is not asked (nor are its follow-ups), and photos that were already asked the complete questionnaire are not asked again; replies are cached so re-runs and re-mapped answers cost no time, and a newer model is a text field away (any MLX-converted vision model by its Hugging Face id). A run asks all switched-on questionnaires in one go per photo and keeps the questions' share of the work warm across photos, so the model only has to look at each new photo and answer — several questionnaires cost no more than one. While a run is going, the Dock icon's badge counts along ("38/3942"), so a glance at the Dock tells you where it is; a running backup shows its transfer speed there instead. The system prompt is yours to edit, and two switches trade time for care: let the model think before it answers, and send photos at full resolution. Before a long run, AI ▸ Preview Auto-Tagging on Selection shows the model's answers for a few selected photos without assigning anything — together with the exact prompt it was sent and its raw reply — so you can tune the wording first. And when you are not sure the model can see something at all, AI ▸ Ask Model on Selection… opens a question box: type anything ("Are two people greeting each other? How can you tell?") and the model answers in plain English for every selected photo, question after question with the model kept loaded, nothing assigned or cached — the way to find the wording that works before it goes into a questionnaire. Model downloads show speed and time left, and an interrupted download continues where it stopped. Apple Silicon only. Nothing touches your files until you accept.

### Smart collections

- Rule-based collections (keyword, rating, filename, keyword count, keyword group, dates) with AND/OR matching, organised in sidebar groups.
- **Child collections** for persistent drill-downs: nest a collection under another and it narrows the parent's result with its own rules — inherited rules show greyed out in the editor, multiple levels fold out in the sidebar.
- **Duplicate** any collection from its context menu: the copy lands next to the original as "NAME (COPY)" with the same rules, ready to be tweaked.
- Fixed sidebar filters for every rating level — including UNRATED — plus ALL PHOTOS and LAST IMPORT.

### Metadata — Lightroom-compatible, automatic

- Ratings, keywords and rotation are written into your image files **automatically** (debounced, crash-safe): `xmp:Rating`, the EXIF orientation tag, `dc:subject`, and the hierarchical `lr:hierarchicalSubject` — the exact format Lightroom Classic reads and writes.
- A **bulk progress panel** appears in the sidebar whenever a change touches 100 or more files at once — a Lightroom import, or renaming or moving a keyword that hundreds of photos carry — so you can see the files being written and when it is safe to quit.

### Lightroom Classic import

- **Library ▸ Import Metadata from Lightroom…** reads a `.lrcat` catalog directly and merges its ratings and keyword hierarchies into photos already in your library — additive, idempotent, and safe: photos are matched by path (with a unique-filename fallback for moved files), anything ambiguous is skipped, tagged with a dated review keyword, and collected in an automatically created smart collection for you to inspect.
- Imports are **incremental**: photos an earlier import already covered are left alone on later runs, so you can import and reorganize your library folder by folder — keywords you have renamed or moved in between are not re-created at their old Lightroom paths. A deliberate full re-import is still one confirmation away.

### MIDI controllers

- Map any pad or key to ratings, navigation, view switching, or keyword toggles.
- **LED feedback** mirrors the current photo's state on your controller; hot-plugging supported.

### Picker

- A standalone first-pass picker (⇧⌘P): browse a folder tree (↑/↓ switch folders, the folder icon below the list picks another tree), step through photos, rotate losslessly, and move keepers into an `_auswahl` subfolder — before anything enters a library.

### Libraries

- A library is a single `Name.ballastlib` package containing one SQLite file — trivially backed up, moved, or inspected.
- Manage any number of libraries; import into closed ones without opening them.
- **Built-in updates:** BallastViewer ▸ Check for Updates… installs new releases in place and relaunches.

## The pixel promise

BallastViewer **never alters image data**. The only thing it ever writes into an image file is metadata (rating, keywords, orientation in the picker) — the compressed image data is copied byte for byte, patched via temp file and atomic replace. This invariant is enforced by tests that compare the JPEG scan / PNG IDAT bytes before and after every write path. Rotation inside a library doesn't even do that: it only touches the database.

## Installation

1. Download the latest `BallastViewer-*.zip` from [Releases](https://github.com/clubmate/BallastViewer/releases/latest) and unzip it into `/Applications`.
2. First launch: the app is ad-hoc signed, so right-click ▸ Open ▸ Open once to get past Gatekeeper.
3. From then on, **BallastViewer ▸ Check for Updates…** keeps you current — updates installed through the app skip the Gatekeeper dance entirely.

Requires macOS 14 or later.

## Building from source

```bash
git clone https://github.com/clubmate/BallastViewer.git
cd BallastViewer

./scripts/build.sh   # xcodegen generate + xcodebuild → build/Build/Products/Debug/BallastViewer.app
./scripts/test.sh    # swift test for BallastCore (fast, no app build needed)
```

Requirements: Xcode 26, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). The `.xcodeproj` is generated from `project.yml`.

## Project layout

| Path | What it is |
|---|---|
| `BallastCore/` | SPM package with all platform-independent logic: models, database (GRDB), query engine, keyword tree, sort/culling rules, MIDI parsing, metadata I/O — fully covered by `swift test`. |
| `App/` | The SwiftUI app: views, view models, services (AppKit/ImageIO/CoreMIDI). |
| `docs/BALLASTVIEW-SPEC.md` | The behavioral contract this app is built against. |
| `docs/PLAN.md` | Roadmap and the documented deviations from the spec. |

Built with Swift 6 (strict concurrency), SwiftUI, and [GRDB](https://github.com/groue/GRDB.swift).
