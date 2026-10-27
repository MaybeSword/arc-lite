# Importing from Arc

ArcLite can read Arc's sidebar file and recreate your Spaces and pinned tabs.

## How to import

1. Open the command bar and choose **Import from Arc** (or bind the `import-arc` action to a key).
2. ArcLite reads the file named by `arc-import-path`. The default is:

   ```
   arc-import-path = ~/Library/Application Support/Arc/StorableSidebar.json
   ```

   Point it at a copy if you prefer. ArcLite only reads the file and never writes to it.
3. A notice reports how many pinned tabs and Spaces were added. Running the import again
   is safe: Spaces are matched by name and pinned tabs by URL within their Space, so nothing is
   duplicated. A URL pinned twice in one Arc Space is added once (the first one, with its folder).

Problems that do not stop the import (a tab without a URL, a dangling id, an unknown item kind)
are written to the log file (`log-file`). A file that is missing, not JSON, or not an Arc
sidebar stops the import with a message saying why.

## What maps to what

| Arc                                                      | ArcLite                                   |
|----------------------------------------------------------|-------------------------------------------|
| Space `title`                                            | Space name (empty title: "Arc Space N"; repeated titles get " 2", " 3") |
| `customInfo.iconType.emoji_v2` (or `emoji` code point)   | Space emoji (else first letter of name)   |
| `customInfo.windowTheme.primaryColorPalette.midTone`     | Space color as `#RRGGBB`                  |
| (else the theme's background color)                      |                                           |
| Pinned section (`containerIDs` after `"pinned"`)         | Pinned tabs                               |
| Item with `data.tab.savedURL`                            | Pinned tab (title: item `title`, else `savedTitle`) |
| Item with `data.list` (or children and no tab data)      | Pinned folder; nested ones become one level named "Outer / Inner" |
| Unpinned section (`"unpinned"`)                          | Counted only, not imported                |
| Favourites (`topAppsContainerIDs`, per profile)          | Parsed, not imported (see below)          |

## What is skipped

- Today (unpinned) tabs. Only their count is read.
- Favourites. The parser returns them per Space (by profile) and per profile, but the app does
  not turn them into pinned tabs. They are shared across every Space of a profile, so adding
  them to each Space would duplicate them. A favourites row can be added later.
- Deep folder structure. Nested folders become one folder level named "Outer / Inner".
  A folder with no tabs anywhere inside is not created (ArcLite folders exist only through their tabs).
- Profiles, split views, easels, notes and other item kinds without a tab URL.
- Cookies, passwords and history. Arc does not store them in this file.

## The ArcLiteImport module

`Sources/ArcLiteImport` is a Foundation-only library with no app dependencies:

```swift
import ArcLiteImport

let sidebar = try ArcImporter.read(contentsOf: url)   // or ArcImporter.parse(data:)
for space in sidebar.spaces {
    space.title; space.emoji; space.colorHex; space.profile
    space.pinned            // [ArcNode]: .tab(ArcTab) or .folder(ArcFolder)
    space.favorites         // favourites of this Space's profile
    space.unpinnedTabCount
}
sidebar.pinnedTabCount; sidebar.folderCount; sidebar.maxFolderDepth
sidebar.favoritesByProfile  // every favourites section, keyed "default" / "custom:<dir>"
sidebar.warnings            // non-fatal problems
```

Errors are `ArcImportError`: `unreadableFile`, `invalidJSON`, `notAnArcSidebar`, `noSpaces`.

The parser targets format `version: 1`. Other versions are parsed best-effort with a warning.
It handles Arc's alternating `[id, object, id, object]` arrays, missing or wrongly typed fields,
dangling ids, cycles, and nesting deeper than 64 levels without crashing.

To check the parser against a real file, run:

```
ARC_SIDEBAR_FILE=/path/to/copy.json swift test --filter testRealFileCountsIfProvided
```

It prints counts only.

The app-side mapping (`Sources/ArcLite/Browser/ArcImport.swift`) is tested in `ArcLiteTests/ArcImportTests`.
With `ARC_SIDEBAR_FILE` set, `testRealFileAdapterIfProvided` also imports the file twice and checks that the
second import adds nothing. It prints counts only.
