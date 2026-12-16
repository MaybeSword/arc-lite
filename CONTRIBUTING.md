# Contributing

Thanks for wanting to help. ArcLite is small on purpose, so a few things matter more than usual.

**Expectations.** ArcLite is maintained by one person for their own use. Issues and pull requests are read when there is time, and some will never be answered or merged. That's not a judgment of your work. If you need a change on your own schedule, fork the project ([FORKING.md](FORKING.md)). Please follow the [Code of Conduct](CODE_OF_CONDUCT.md), and report security problems privately as described in [SECURITY.md](SECURITY.md).

## Building

You need macOS 14 or later and Xcode 26 or later. No other tools.

```sh
./scripts/build-app.sh     # build/ArcLite.app
swift test                 # run before sending anything
```

Run it against a throwaway profile so you don't touch your real tabs and cookies:

```sh
open -n build/ArcLite.app --args --config /tmp/arclite-dev/config
```

## Before you open a pull request

- Keep it to one change. Small pull requests get read the same day; big ones wait.
- Add a test when the change has logic in it. UI-only changes can skip that, but say how you
  checked them, ideally with a screenshot.
- New settings go in `Sources/ArcLite/Config/Schema.swift`. The default config file, `--list-options`
  and `docs/config.md` are all made from it. Run `scripts/build-app.sh` to refresh the docs.
- New icons go in `Resources/Icons` as SVG on the 16 unit grid with a 1.5 stroke, then run
  `scripts/gen-icons.sh`. Look at an existing icon first and match it.
- No new dependencies unless there's a very good reason. Ask in an issue first.
- If it touches navigation, permissions, downloads, cookies, passwords, the import or scripts injected into
  pages, explain in the pull request what could go wrong and how the change prevents it.
- If it touches memory, run `bench/run.sh` before and after and put both numbers in the pull request.

## Style

Follow the code around you. Short names, few comments, and a comment only when the reason isn't
obvious from the code.

## Reporting bugs

Use the bug template. The log at `~/Library/Logs/ArcLite/arclite.log` often says what went wrong.
