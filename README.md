# Fleet Desktop Toast Prototype

A throwaway prototype of a borderless, native macOS "toast" notification — the
kind Fleet Desktop might show for an "update required" nudge. It's a small
AppKit app that hosts a `WKWebView` in a rounded, shadowed, no-title-bar
window with a slide-in/out animation, loading a local HTML file so the UI can
be iterated on without a running Fleet server.

## Requirements

- macOS 13+
- Xcode Command Line Tools (for `swiftc`) — install with `xcode-select --install` if you don't already have them

## Build

```sh
./build-app.sh
```

Compiles `ToastPrototype.swift` and assembles `build/Fleet Toast.app`,
bundling `toast.html` and `assets/` as resources.

## Run

```sh
./run.sh [style] [position]
```

- `style`: `glass` (default, native frosted vibrancy) | `solid` (opaque light/dark)
- `position`: `top` (default, top-right) | `bottom` (bottom-right) | `center`

Builds the app first if `build/` doesn't exist yet, then launches it. Each
run opens a fresh instance (`open -n`), so you can launch multiple variations
side by side to compare them. Click any button, or "Later"/"Close", to
dismiss the toast.

Examples:

```sh
./run.sh glass top
./run.sh solid center
```

## Files

- `ToastPrototype.swift` — the AppKit app: window, styling, animation, CLI arg handling
- `toast.html` — the toast content (rendered in the WKWebView)
- `assets/` — logos/icons referenced by `toast.html`
- `build-app.sh` — compiles the app bundle
- `run.sh` — builds (if needed) and launches a variation
