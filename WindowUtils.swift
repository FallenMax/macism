import Cocoa
import Foundation

/// The app that owned the frontmost focus before `showTemporaryInputWindow`
/// stole it. Captured once per invocation so we can hand focus back
/// explicitly, instead of relying on `app.terminate` firing quickly enough
/// for the window server to restore focus automatically.
private var previousFrontmostApp: NSRunningApplication?

func createWindow(x: CGFloat, y: CGFloat, width: CGFloat,
                  height: CGFloat) -> NSWindow {
    // `.titled` must stay — a borderless window cannot become key, and
    // being the key window is what triggers the input-source refresh.
    let window = NSWindow(
        contentRect: NSRect(x: x, y: y, width: width, height: height),
        styleMask: [.titled],
        backing: .buffered,
        defer: false
    )

    // Make the window visually imperceptible. We still need it to become
    // key (so macOS actually commits the CJKV input source switch), but
    // we don't want a purple square flashing in the corner when the
    // 1 ms teardown is delayed.
    window.isOpaque = false
    window.backgroundColor = NSColor.clear
    window.alphaValue = 0.0
    window.titlebarAppearsTransparent = true
    window.level = .screenSaver
    window.collectionBehavior = [.canJoinAllSpaces, .stationary]
    window.hidesOnDeactivate = true
    // Stable, greppable title so external window managers (yabai, etc.)
    // can identify and ignore this transient focus-refresh window.
    window.title = "macism-focus-refresh"

    window.makeKeyAndOrderFront(nil)

    return window
}

/// Restore focus to whichever app was frontmost before we stole it.
/// Using both the modern and legacy APIs keeps us compatible across
/// macOS versions; either call is a no-op if the app is already active.
private func restorePreviousFrontmostApp() {
    guard let app = previousFrontmostApp else { return }
    if #available(macOS 14.0, *) {
        app.activate()
    } else {
        app.activate(options: [.activateIgnoringOtherApps])
    }
}

// Function to show a temporary window with text input focus
func showTemporaryInputWindow(waitTimeMs: Int) {
    // skip
    if waitTimeMs == 0 {
        return
    }
    // Handle wait time and app termination
    let waitTime = waitTimeMs < 0 ? 1 : waitTimeMs

    // Capture the frontmost app BEFORE we change activation policy or
    // activate ourselves, so the handle points at e.g. VSCode rather
    // than macism itself.
    previousFrontmostApp = NSWorkspace.shared.frontmostApplication

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    // Get main screen dimensions to position window in bottom-right
    guard let screen = NSScreen.main else { return }
    let screenRect = screen.visibleFrame

    // A 1x1 window keeps the effective screen footprint minimal; with
    // alphaValue=0 it is invisible anyway, but this is extra insurance
    // against any compositor edge case that still draws something.
    let windowWidth: CGFloat = 1
    let windowHeight: CGFloat = 1
    let xPos = screenRect.maxX - windowWidth - 8 // Margin from right
    let yPos = screenRect.minY + 8 // Margin from bottom

    let _ = createWindow(x: xPos, y: yPos, width: windowWidth,
                         height: windowHeight)

    // Force app to activate and take focus, ignoring other apps
    app.activate(ignoringOtherApps: true)
    let waitTimeSeconds = TimeInterval(waitTime) / 1000.0
    DispatchQueue.main.asyncAfter(deadline: .now() + waitTimeSeconds) {
        // Hand focus back explicitly first. This is the core fix: even
        // if `app.terminate` is delayed by scheduler pressure, VSCode (or
        // whichever app was frontmost) is re-activated immediately and
        // regains key-window status, so the user keeps typing into it.
        restorePreviousFrontmostApp()
        // Terminate the application
        app.terminate(nil)
    }
    app.run()
}
