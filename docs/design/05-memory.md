# Memory

- Restored tabs do not load until selected (`tab-lazy-restore`).
- Background tabs freeze after `tab-freeze-timeout`: media and animations pause. WebKit already throttles timers in hidden views.
- After `tab-discard-timeout` the web view is destroyed. The tab keeps its URL and title and reloads when selected.
- See `docs/memory.md` for measured numbers.
