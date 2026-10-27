# Sidebar tree, windows, history and blocking

## Folders are a tree

Each Space keeps its pinned section as a tree: a root folder holding tabs and folders, in order. Folders can be empty and remember whether they are collapsed. `state.json` stores the tree in `pinnedTree`. It also still writes the old flat `pinned` list with "Outer / Inner" folder names, so an older build can read the file. An older file without `pinnedTree` is turned into nested folders on load.

Arc import now keeps the real nesting, empty folders included. A folder matches an existing one by name at the same level, and a tab is skipped if its URL is already pinned in that Space. Importing twice adds nothing.

## Drag and drop

Moves are plain model operations (`Space.move`), unit tested apart from the UI. A drop index counts the dragged row itself, so the move removes the item first and shifts the index when it came from earlier in the same list. A folder can't move into itself or into Today. A click selects on mouse up, so dragging never loads the page you pick up.

## Windows

Windows share the Spaces and tabs. Each window has its own Space and its own selected tab per Space. A WebKit view can be in one place at a time, so selecting a tab moves its page into that window, and any other window showing it gets a "Show Here" placeholder. Closing a window keeps its tabs. Only the main window's Space is restored at launch.

## Peek

A link from a pinned tab to another site (compared by the last two parts of the host name, so mail.google.com and docs.google.com count as one site) opens in a floating card instead of replacing the pinned page. Shift-click always peeks. The card uses the Space's cookies. "Open as Tab" keeps the same page and history as a Today tab.

## History and archive

History is one entry per Space and URL, with a visit count and last visit. Ranking is the square root of visits divided by age in weeks, plus a bonus when the query starts the site name. 10,000 entries take about 2 MB and search in well under a frame. Closed Today tabs and tabs closed by `tab-archive-timeout` go to the archive (before, auto-archived tabs were lost). Files are written off the main thread, in order, and at quit.

## Content blocking

Filter lists in Adblock Plus syntax are converted to WebKit content rules (`FilterList.swift`). Only rules that can be said exactly are kept. Regex rules, `$redirect`, `$csp`, script injection and procedural selectors are skipped. Exceptions only cancel rules in the same compiled list, so each list ends with every exception and the allow list. EasyList plus EasyPrivacy (132,000 lines) become about 110,000 rules in 3 lists, converted in 1.4 s and compiled by WebKit in about 3 s the first time. Later launches look the compiled lists up instead. If WebKit rejects a list, it is compiled again without element hiding, so network blocking still works.

Blocked requests never start, which saves memory and CPU on heavy sites. Favicons are fetched outside WebKit and are not filtered.
