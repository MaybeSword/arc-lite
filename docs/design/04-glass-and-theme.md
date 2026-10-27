# Glass and wallpaper theme

- The window is transparent. A glass view (NSVisualEffectView, or Liquid Glass on macOS 26) fills it. The page sits on top with rounded corners and an inset.
- `window-glass-blur` uses the private `CGSSetWindowBackgroundBlurRadius` call, looked up at runtime. If it is missing, the key does nothing.
- The wallpaper watcher reads `NSWorkspace.desktopImageURL`. Still images load through ImageIO. Dynamic HEIC and Aerial videos fall back to a Quick Look thumbnail.
- It checks on Space change, screen change, a distributed notification, and every `wallpaper-poll-interval`.
- The palette: the image is shrunk to 48x48 and colors are bucketed. The biggest bucket is the dominant color. Accents are the most common saturated buckets with distinct hues. If the image has too few, the accents are made by rotating the hue.
- Text contrast: the sidebar background is estimated from the material, the see-through part and the tint. Every text color is pushed toward black or white until it meets `min-text-contrast`.
