import AppKit
import WebKit

/// Append a line to /tmp/fleet-toast-debug.log so we can see what's happening
/// even when launched via `open` (where stdout/NSLog go to the unified log).
func dbg(_ msg: String) {
    let line = msg + "\n"
    let path = "/tmp/fleet-toast-debug.log"
    if let h = FileHandle(forWritingAtPath: path) {
        h.seekToEndOfFile()
        h.write(line.data(using: .utf8)!)
        h.closeFile()
    } else {
        try? line.data(using: .utf8)!.write(to: URL(fileURLWithPath: path))
    }
}

// MARK: - Prototype config
//
// A throwaway prototype to feel out a borderless, bottom-right "toast" window
// hosting a WKWebView. No title bar, no traffic lights — just rounded corners,
// a shadow, and a slide-in animation. During prototyping it loads a local HTML
// file so we can iterate on the UI without a running Fleet server.

private enum Config {
    /// Toast size (points). Matches the Figma "update UI" card (525×318).
    static let size = NSSize(width: 525, height: 318)

    /// Gap from the screen's bottom-right working area.
    static let margin: CGFloat = 16

    /// Corner radius of the toast card.
    static let cornerRadius: CGFloat = 20

    /// Transparent padding around the card so the soft drop shadow has room to
    /// render without clipping at the window edge (the window itself is invisible;
    /// only the card + shadow show). Must exceed the shadow's blur + offset reach.
    static let shadowPadding: CGFloat = 70

    /// Use macOS 26 (Tahoe) Liquid Glass (NSGlassEffectView) when available.
    /// Set false to force the older NSVisualEffectView path for comparison.
    static let useLiquidGlass = false

    /// Optional tint for the Liquid Glass material (nil = untinted glass).
    static let glassTint: NSColor? = nil

    /// Fallback frost material (pre-Tahoe). Shown behind the transparent webview.
    /// Try: .hudWindow, .popover, .menu, .sidebar, .underWindowBackground, .fullScreenUI
    static let glassMaterial: NSVisualEffectView.Material = .popover

    /// Slide-in / slide-out animation duration.
    static let animationDuration: TimeInterval = 0.35

    /// Local HTML file to load (resolved relative to this source file's dir at runtime
    /// via the path passed on the command line, or defaulting to ./toast.html).
    static let defaultHTML = "toast.html"
}

// MARK: - Variations

/// Where the toast is anchored on screen.
enum ToastPosition: String {
    case top      // top-right
    case bottom   // bottom-right
    case center
}

/// How the card is backed.
enum ToastStyle: String {
    case glass    // native frosted vibrancy
    case solid    // opaque white (light) / dark grey (dark)
}

// MARK: - App entry

@main
struct ToastPrototypeMain {
    static func main() {
        let app = NSApplication.shared
        // .accessory = no Dock icon, no menu bar — behaves like a background agent
        // that just throws up a toast. Use .regular if you want it in the Dock.
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var toast: ToastWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        dbg("=== launch \(CommandLine.arguments) policy=\(NSApp.activationPolicy().rawValue) ===")
        let position = ToastPosition(rawValue: Self.flag("--position") ?? "") ?? .top
        let style = ToastStyle(rawValue: Self.flag("--style") ?? "") ?? .glass
        let htmlURL = resolveHTMLURL()
        dbg("style=\(style) position=\(position) html=\(htmlURL.path)")
        let toast = ToastWindow(htmlURL: htmlURL, position: position, style: style)
        self.toast = toast
        toast.onDismiss = { [weak self] in
            self?.toast = nil
            // For the prototype, quit once the toast is dismissed.
            NSApp.terminate(nil)
        }
        toast.present()
    }

    /// Reads `--name value` from the command line, if present.
    private static func flag(_ name: String) -> String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// Resolve the HTML file to display. Priority:
    ///   1. `--html /path/to/page.html`
    ///   2. toast.html bundled in the .app Resources
    ///   3. toast.html in the current working directory (bare-binary dev runs)
    private func resolveHTMLURL() -> URL {
        if let path = Self.flag("--html") {
            return URL(fileURLWithPath: path)
        }
        if let bundled = Bundle.main.url(forResource: "toast", withExtension: "html") {
            return bundled
        }
        let cwd = FileManager.default.currentDirectoryPath
        return URL(fileURLWithPath: cwd).appendingPathComponent(Config.defaultHTML)
    }
}

/// Borderless panels can't become key by default, which would block the
/// webview from receiving keyboard input (needed for the 1/2/3 state switch).
final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Opaque card backing for the "solid" style: white in light mode, dark grey in
/// dark mode. Repaints automatically when the system appearance changes.
final class SolidCardView: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        layer?.backgroundColor = (isDark ? NSColor(white: 0.16, alpha: 1) : .white).cgColor
    }
}

// MARK: - Toast window

/// A borderless, non-activating panel anchored to the bottom-right corner.
/// Hosts a WKWebView with rounded corners and a drop shadow.
final class ToastWindow: NSObject, WKScriptMessageHandler {
    private let panel: NSPanel
    private let webView: WKWebView
    private let htmlURL: URL
    private let position: ToastPosition
    private let style: ToastStyle

    /// Called when the toast wants to go away (user clicked dismiss, or auto-timeout).
    var onDismiss: (() -> Void)?

    /// True once the HTML has finished its first load.
    private var didLoadOnce = false
    /// Set when present() is requested before the HTML has loaded; consumed on didFinish.
    private var pendingPresent = false

    init(htmlURL: URL, position: ToastPosition = .top, style: ToastStyle = .glass) {
        self.htmlURL = htmlURL
        self.position = position
        self.style = style

        // Borderless, floating, non-activating panel — shows without stealing focus,
        // like a real notification toast.
        // The window is larger than the visible card by `shadowPadding` on each
        // side, leaving transparent room for a soft custom drop shadow.
        let pad = Config.shadowPadding
        let cardRect = NSRect(x: pad, y: pad, width: Config.size.width, height: Config.size.height)
        let fullRect = NSRect(x: 0, y: 0, width: Config.size.width + 2 * pad, height: Config.size.height + 2 * pad)
        panel = KeyablePanel(
            contentRect: fullRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // we draw a softer, alert-like shadow ourselves
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false

        // WebView with a bridge so the HTML can call back into native code.
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let contentController = WKUserContentController()
        config.userContentController = contentController
        let cardBounds = NSRect(origin: .zero, size: Config.size)
        webView = WKWebView(frame: cardBounds, configuration: config)
        webView.setValue(false, forKey: "drawsBackground") // transparent so glass shows through
        webView.wantsLayer = true
        webView.layer?.backgroundColor = NSColor.clear.cgColor
        // No rounded mask on the webview: the HTML corners are already transparent
        // (.card is rounded, body transparent), so the webview's square corners show
        // nothing. Leaving it unmasked lets the CSS border draw its full rounded
        // corners — a webview mask at the same radius would shave the border off at
        // the corners. The glass blur itself stays rounded via the maskImage below.
        // Avoid the opaque (black in dark mode) flash before the blur composites,
        // e.g. when switching Spaces.
        if #available(macOS 12.0, *) {
            webView.underPageBackgroundColor = .clear
        }

        super.init()

        contentController.add(self, name: "toast")
        webView.navigationDelegate = self

        // Transparent root view filling the window. Does NOT clip, so the card's
        // soft shadow can render into the surrounding padding.
        let root = NSView(frame: fullRect)
        root.wantsLayer = true
        root.layer?.masksToBounds = false

        webView.autoresizingMask = [.width, .height]

        // Dedicated shadow view BEHIND the card to elevate the toast off the desktop.
        // Independent of the glass type and stronger than the glass's own shadow, so
        // the toast separates from same-tone backgrounds (the adaptive HTML border
        // handles the dark-on-dark case where a shadow alone is invisible).
        let shadowView = NSView(frame: cardRect)
        shadowView.wantsLayer = true
        // Rounded opaque backing (hidden behind the card) for the shadow to cast from.
        shadowView.layer?.cornerRadius = Config.cornerRadius
        shadowView.layer?.backgroundColor = NSColor.black.cgColor
        shadowView.layer?.masksToBounds = false
        // Use NSShadow (not layer.shadow*) — AppKit layer-backed views don't render
        // manual layer shadows reliably; NSView.shadow does.
        let dropShadow = NSShadow()
        dropShadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
        dropShadow.shadowBlurRadius = 24
        dropShadow.shadowOffset = NSSize(width: 0, height: -10)
        shadowView.shadow = dropShadow
        root.addSubview(shadowView)

        // The card view: frosted glass or an opaque solid, depending on style.
        let card: NSView
        webView.frame = NSRect(origin: .zero, size: Config.size)
        switch style {
        case .glass:
            if #available(macOS 26.0, *), Config.useLiquidGlass {
                let glass = NSGlassEffectView(frame: cardRect)
                glass.cornerRadius = Config.cornerRadius
                glass.tintColor = Config.glassTint
                glass.contentView = webView // clipped to cornerRadius
                card = glass
            } else {
                // Behind-window vibrancy, rounded via maskImage.
                let glass = NSVisualEffectView(frame: cardRect)
                glass.material = Config.glassMaterial
                glass.blendingMode = .behindWindow
                glass.state = .active
                glass.maskImage = Self.roundedMaskImage(cornerRadius: Config.cornerRadius)
                glass.addSubview(webView)
                card = glass
            }
        case .solid:
            // Opaque card — white in light mode, dark grey in dark mode (auto-updates
            // with the system appearance via SolidCardView.updateLayer).
            let solid = SolidCardView(frame: cardRect)
            solid.wantsLayer = true
            solid.layer?.cornerRadius = Config.cornerRadius
            solid.layer?.masksToBounds = true
            solid.addSubview(webView)
            card = solid
        }

        root.addSubview(card)
        panel.contentView = root

        webView.loadFileURL(htmlURL, allowingReadAccessTo: htmlURL.deletingLastPathComponent())
    }

    /// Request the toast be shown. To avoid a flash of empty window, we wait for
    /// the HTML's first load (didFinish) before actually ordering the window in.
    /// A timeout fallback shows it anyway if the load stalls.
    func present() {
        if didLoadOnce {
            showNow()
            return
        }
        pendingPresent = true
        // Fallback: don't stay invisible forever if the load never finishes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self = self, self.pendingPresent else { return }
            dbg("present: load timeout — showing anyway")
            self.pendingPresent = false
            self.showNow()
        }
    }

    /// Position bottom-right and fade in. Assumes the page has rendered.
    private func showNow() {
        // Prefer the screen under the mouse cursor — with multiple displays this is
        // where the user is actually looking. Falls back to the main screen.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen = screen else {
            dbg("present: NO SCREEN")
            return
        }
        let vf = screen.visibleFrame
        dbg("present: screens=\(NSScreen.screens.count) main.visibleFrame=\(NSStringFromRect(vf))")

        // Window is padded by shadowPadding on every side; offset the origin so the
        // visible card (not the transparent padding) lands at the requested anchor.
        let pad = Config.shadowPadding
        let fullSize = NSSize(width: Config.size.width + 2 * pad, height: Config.size.height + 2 * pad)

        // Right edge for top/bottom; horizontally centered for center.
        let rightX = vf.maxX - Config.size.width - Config.margin - pad
        let centerX = vf.midX - fullSize.width / 2
        let topY = vf.maxY - Config.size.height - Config.margin - pad
        let bottomY = vf.minY + Config.margin - pad
        let centerY = vf.midY - fullSize.height / 2

        let finalOrigin: NSPoint
        switch position {
        case .top:    finalOrigin = NSPoint(x: rightX, y: topY)
        case .bottom: finalOrigin = NSPoint(x: rightX, y: bottomY)
        case .center: finalOrigin = NSPoint(x: centerX, y: centerY)
        }
        dbg("present: position=\(position) finalOrigin=\(NSStringFromPoint(finalOrigin))")

        // Place at the final, on-screen position and fade in. (Window-frame
        // slide animation is unreliable for borderless non-activating panels —
        // it silently no-ops — so we animate alpha instead.)
        panel.setFrame(NSRect(origin: finalOrigin, size: fullSize), display: true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(webView) // route key events to the webview
        NSApp.activate(ignoringOtherApps: true)

        // Clean fade-in. (A layer/window slide makes the glass re-blur every frame,
        // which looks janky — fade reads as smoother with the material.)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Config.animationDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }

        dbg("present: after order — isVisible=\(panel.isVisible) frame=\(NSStringFromRect(panel.frame)) level=\(panel.level.rawValue)")
    }

    /// Slide out and notify the owner.
    func dismiss() {
        guard let screen = NSScreen.main else { onDismiss?(); return }
        let vf = screen.visibleFrame
        let offOrigin = NSPoint(x: panel.frame.origin.x, y: vf.minY - Config.size.height)

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = Config.animationDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrameOrigin(offOrigin)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            self?.panel.orderOut(nil)
            self?.onDismiss?()
        })
    }

    /// A resizable, rounded-rect mask image for NSVisualEffectView. The cap insets
    /// keep the corners crisp while the straight edges stretch to any size.
    private static func roundedMaskImage(cornerRadius r: CGFloat) -> NSImage {
        let edge = r * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
            NSColor.black.setFill()
            path.fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        image.resizingMode = .stretch
        return image
    }

    // MARK: - JS bridge

    /// Receives messages from the HTML: window.webkit.messageHandlers.toast.postMessage({action: "..."})
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let action = body["action"] as? String else { return }

        switch action {
        case "dismiss", "remindLater":
            NSLog("Toast prototype: action=%@", action)
            dismiss()
        case "updateNow":
            NSLog("Toast prototype: action=updateNow (would trigger update flow)")
            dismiss()
        default:
            NSLog("Toast prototype: unknown action=%@", action)
        }
    }
}

// MARK: - WKNavigationDelegate

extension ToastWindow: WKNavigationDelegate {
    /// First paint is complete — now it's safe to show the window without a flash
    /// of empty/blank content. One extra runloop turn lets the compositor commit
    /// the first frame before we fade in.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !didLoadOnce else { return }
        didLoadOnce = true
        dbg("didFinish: page loaded")
        guard pendingPresent else { return }
        pendingPresent = false
        DispatchQueue.main.async { [weak self] in
            self?.showNow()
        }
    }
}

