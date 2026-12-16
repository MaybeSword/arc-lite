# Security

## No guarantees

ArcLite is maintained by one person for their own use. Security fixes are made when the maintainer needs them. There is **no promised response time, no supported-versions policy and no guarantee that a reported problem will be fixed**. The software is provided as is, under the [MIT License](LICENSE).

If you use ArcLite or a fork of it, you are responsible for:

- keeping macOS up to date, since it updates WebKit, the engine that handles web content;
- pulling, rebuilding and reinstalling ArcLite to pick up fixes;
- reviewing changes before you build them, especially in a fork;
- deciding which accounts and data you trust it with.

## Reporting a vulnerability

Please report privately rather than in a public issue:

1. Use GitHub's **Report a vulnerability** button on the repository's Security tab (private vulnerability reporting), if it is enabled.
2. Otherwise, open an issue that says only that you have a security report and how to reach you. Don't include details.

Include the ArcLite commit, your macOS version, what an attacker can do, and steps to reproduce. You'll get a reply if and when the maintainer can look at it. You're free to publish your findings after 90 days, or sooner if a fix ships.

Vulnerabilities in WebKit itself belong to Apple: see [Apple Security Research](https://security.apple.com).

## What is in scope

ArcLite's own code: the sidebar and window controller, navigation and permission policy, downloads, the Arc import (including the decryption of Arc's cookies and passwords), the Keychain password and address store, the fill scripts injected into pages, the config parser and the content blocker.

Out of scope: WebKit and macOS bugs, problems that need an attacker to already control your user account, and missing features that mainstream browsers have (listed below).

## Known limitations

These are known and accepted for now. They are not vulnerabilities to report, but you should know about them:

- **No automatic updates.** A fixed bug stays in your copy until you rebuild.
- **Ad-hoc code signing.** Local builds aren't signed with a Developer ID, so macOS asks for Keychain and privacy permissions again after each rebuild.
- **Plain HTTP pages still load** when a site has no HTTPS. ArcLite tries HTTPS first (`https-first`, macOS 15.2 or later) and falls back silently; the address bar then shows an open lock. There is no warning before the fallback.
- **Some private WebKit preferences are used** (for example for Picture in Picture). macOS updates can change how they behave.
- **The Web Inspector** can be turned on with `developer-extras`.
- **Phishing and malware warnings come from WebKit**, the same service Safari uses. ArcLite turns it on explicitly. It only knows sites that are already reported.
- **No security team, fuzzing or outside audit.** The code has had automated reviews, recorded in the git history, but no professional audit.

## How sensitive data is stored

| Data | Where |
|---|---|
| Cookies and site data | WebKit's data store, one per Space, under `~/Library/WebKit` |
| Passwords | macOS Keychain, service `ArcLite.Passwords.<profile>.<origin>` |
| Addresses | macOS Keychain, service `ArcLite.Autofill.<profile>` |
| Tabs, history, archive | JSON files in `~/Library/Application Support/ArcLite` |
| Arc's data during import | Temporary copies in a private temp folder, deleted after reading. Arc's own files are only read |
