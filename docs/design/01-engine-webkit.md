# Engine: WebKit, not Chromium

**Choice.** ArcLite uses WKWebView, the WebKit that ships with macOS.

**Why.**
- Memory. WebKit shares system frameworks with the rest of macOS and runs fewer, smaller helper
  processes than Chromium. Low RAM use was the main point of the project.
- Size of the job. A Chromium fork means a source build: 50 to 70 GB of disk and hours per build,
  plus rebasing patches every few weeks. WebKit is already on every Mac.
- Updates. There's no engine version to pin or bump. A macOS update updates the engine.

**Cost.**
- No Chrome Web Store extensions.
- Sites that block Safari block ArcLite too. Google sign-in works the same as in Safari.
- Some web platform features arrive later than in Chrome.

**Codecs.** WebKit on macOS plays H.264, HEVC, AAC, VP9 and Opus through the system. No codec
work was needed.
