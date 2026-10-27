# Engine: WebKit, not Chromium

**Choice.** ArcLite uses WKWebView, the system WebKit.

**Why.**
- Flecha and Crest both need a Chromium source build. That takes 50 to 70 GB of disk and 4 to 8 hours. This Mac had 20 GB free.
- You chose WebKit at about 23:40 because you want low RAM use. WebKit shares system frameworks and uses fewer and smaller processes than Chromium.
- WebKit ships with macOS. There is nothing to download, pin, or bump. A macOS update updates the engine.

**Cost.**
- No Chrome Web Store extensions.
- Sites that block Safari block ArcLite too. Google sign-in works as it does in Safari.
- Some web platform features arrive later than in Chrome.

**Codecs.** WebKit on macOS plays H.264, HEVC, AAC, VP9 and Opus through the system. No codec work was needed.
