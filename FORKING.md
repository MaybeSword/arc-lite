# Forking ArcLite

ArcLite is meant to be forked. If you loved Arc and want a browser that works the way you do, take this one and change whatever you like. This page covers what to change first and what keeping a fork healthy involves.

## Your fork is your responsibility

The upstream repository is maintained for one person's use, with no promises (see [SECURITY.md](SECURITY.md)). Once you fork it:

- **You maintain it.** Upstream fixes reach you only if you merge them. Upstream may also change direction, break things or stop.
- **You own its security.** If other people use your fork, you are the one they rely on for fixes.
- **You decide what is safe** to ship to your users, and you should tell them plainly what you do and don't guarantee.

## First changes

1. **Name and icon.** Pick your own name and icon. Don't use Arc's name, logo or artwork; Arc is a trademark of The Browser Company. If you publish your fork, avoid names that suggest it is an official Arc product.
2. **Bundle identifier.** Change `CFBundleIdentifier` in `Resources/Info.plist` (it is `dev.arclite.browser`) to one you own, for example `com.yourname.browser`. A new identifier gets a fresh profile, so it won't collide with an ArcLite install.
3. **App name.** `CFBundleName` and `CFBundleDisplayName` in `Resources/Info.plist`, the product name in `Package.swift`, and the app name in `scripts/build-app.sh` and `scripts/install.sh`.
4. **Keychain service names.** `ArcLite.Passwords` in `Sources/ArcLite/Passwords/PasswordStore.swift` and `ArcLite.Autofill` in `Sources/ArcLite/Import/ArcSecrets.swift`, so your fork's saved logins stay separate.
5. **Config location.** `~/.config/arclite` is set in `Sources/ArcLite/Config/ConfigManager.swift`. Change it if your fork shouldn't share a config with ArcLite.
6. **README and SECURITY.md.** Describe your fork's own maintenance promises and how to report problems to you.

Keep the [LICENSE](LICENSE) file. MIT requires the copyright and permission notice to stay with the code.

## Keeping a fork healthy

- **Follow macOS releases.** New macOS versions change WebKit and AppKit. Build and run the tests on each new macOS and Xcode.
- **Merge upstream fixes** if you want them: `git remote add upstream <url>`, then `git fetch upstream` and merge or cherry-pick.
- **Run the tests** before every build you use: `swift test`. `scripts/test-full.sh` adds the slower checks; see [docs/transition-checks.md](docs/transition-checks.md).
- **Review the security notes** in [SECURITY.md](SECURITY.md) and close the known limitations that matter to your users.
- **Sign and notarize** if you give your build to anyone else: [PUBLISHING.md](PUBLISHING.md). Unsigned apps passed around are a bad habit to teach people.
- **Keep the content-blocking lists current.** They download automatically while `content-blocking` is on. If you ship your own lists, update them.

## Where things are

The [project layout](README.md#project-layout) in the README maps the source folders. The [design notes](docs/design) explain why things are built the way they are. Read them before reworking a part, since several choices (one WebKit data store per Space, the text config, tab lifecycle) affect many files.
