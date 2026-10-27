# Spaces and cookies

- Each Space gets its own `WKWebsiteDataStore(forIdentifier:)`. Cookies, local storage, cache and logins are separate.
- The store ID is a UUID derived from the Space name (SHA-256). It is stable without extra state. Renaming a Space gives it a new, empty store.
- `space-separate-cookies = false` puts all Spaces in the default store. It needs a restart.
- Moving a tab to another Space reloads it in that Space's store.
- Pinned tabs return to their pinned URL when closed, like Arc. Today tabs close after `tab-archive-timeout`.
