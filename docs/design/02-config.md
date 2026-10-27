# Config system

- One schema (`Sources/ArcLite/Config/Schema.swift`) lists every option: key, type, default, description, whether it needs a restart.
- The parser, validation, the default file, `--list-options` and `docs/config.md` are all generated from that list. A unit test checks that the default file and the docs cover every key.
- Values are strings until read through typed accessors. They are validated when loaded, so readers never see a bad value.
- A bad single value keeps the last good value. A bad entry in a repeatable key is dropped and the others stay.
- `keybind` adds to the defaults, like Ghostty. Other repeatable keys replace their defaults, so you can remove the default Spaces.
- The watcher uses FSEvents on the folders that hold the config files. Editors that save by replacing the file still trigger a reload.
- Unknown keys get a "did you mean" hint. Keys over 64 characters skip the hint so a junk line cannot stall a reload.
