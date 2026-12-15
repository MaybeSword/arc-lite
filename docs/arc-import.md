# Importing from Arc

ArcLite can read Arc's sidebar file and recreate your Spaces and pinned tabs.

## How to import

1. Quit Arc to flush pending changes. In ArcLite, open Settings or the command bar and choose **Import from Arc** (or bind the `import-arc` action to a key).
2. ArcLite reads the file named by `arc-import-path`. The default is:

   ```
   arc-import-path = ~/Library/Application Support/Arc/StorableSidebar.json
   ```

   Point it at a copy if you prefer. ArcLite only reads the file and never writes to it.
3. Choose pinned tabs and folders, Favorites, Today tabs, and optional browsing history. Click **Import**. The result reports new Spaces and tabs. A second import recognizes Arc item IDs even after renaming folders. Separate pins for the same URL stay separate. Older pins without IDs match by URL. Closing or archiving an imported Today tab prevents it from returning on the next import.

History is off by default. When selected, ArcLite reads a temporary snapshot of the `History` database under `User Data/Default` or `User Data/Profile N` beside the sidebar file. Each linked profile's history goes to its first Space. Shared profiles are read once. ArcLite keeps the latest visit per Space and URL within your configured history limit. If an Arc profile is unavailable, the result reports the number of unreadable profiles. History import requires history recording to be enabled.

Problems that do not stop the import (a tab without a URL, a dangling id, an unknown item kind)
are written to the log file (`log-file`). A file that is missing, not JSON, or not an Arc
sidebar stops the import with a message saying why.

## What maps to what

| Arc                                                      | ArcLite                                   |
|----------------------------------------------------------|-------------------------------------------|
| Space `title`                                            | Space name (empty title: "Arc Space N"; repeated titles get " 2", " 3") |
| `customInfo.iconType.emoji_v2` (or `emoji` code point)   | Space icon: the nearest one in the icon set, else the first letter |
| `customInfo.windowTheme.primaryColorPalette.midTone`     | Space color as `#RRGGBB`                  |
| (else the theme's background color)                      |                                           |
| Pinned section (`containerIDs` after `"pinned"`)         | Pinned tabs                               |
| Item with `data.tab.savedURL`                            | Pinned tab (title: item `title`, else `savedTitle`) |
| Item with `data.list` (or children and no tab data)      | Pinned folder, nested the same way as in Arc (empty ones too) |
| Unpinned section (`"unpinned"`)                          | Today tabs in sidebar order                |
| Favourites (`topAppsContainerIDs`, per profile)          | A Favorites folder in the first Space of that profile |

## What is skipped

- Non-web URLs and URLs containing credentials.
- Profiles, split views, easels, notes and other item kinds without a tab URL.
- Cookies and passwords. Sign in to your sites again after importing.

## The ArcLiteImport module

`Sources/ArcLiteImport` is a Foundation-only library with no app dependencies:

```swift
import ArcLiteImport

let sidebar = try ArcImporter.read(contentsOf: url)   // or ArcImporter.parse(data:)
for space in sidebar.spaces {
    space.title; space.emoji; space.colorHex; space.profile   // emoji is Arc's raw value
    space.pinned            // [ArcNode]: .tab(ArcTab) or .folder(ArcFolder)
    space.favorites         // favourites of this Space's profile
    space.today             // [ArcTab] in display order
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
