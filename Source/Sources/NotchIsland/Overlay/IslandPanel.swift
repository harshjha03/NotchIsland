import AppKit
import SwiftUI

/// The island surface: a borderless, non-activating panel pinned over the
/// notch (or floating at the top-center of a non-notched display).
///
/// The panel itself is a fixed transparent window sized to the *expanded*
/// bounds; the black shape inside animates between collapsed and expanded
/// with a SwiftUI spring. Fully transparent pixels pass clicks through to
/// windows beneath, so the oversized frame doesn't block the menu bar.
@MainActor
final class IslandPanel: NSPanel {

    /// Extra points beyond the notch so the black shape merges with the
    /// hardware cutout instead of leaving a hairline seam.
    private static let widthOverhang: CGFloat = 8
    private static let collapsedRadius: CGFloat = 10

    /// How far the island grows beyond its collapsed size when expanded.
    private static let expandedExtraWidth: CGFloat = 370
    private static let expandedHeight: CGFloat = 195

    /// Fallback capsule size for displays without a notch.
    private static let capsuleSize = NSSize(width: 200, height: 30)

    init(screen: NSScreen, viewModel: IslandViewModel) {
        let collapsedSize = Self.collapsedSize(on: screen)
        let panelSize = NSSize(
            width: min(collapsedSize.width + Self.expandedExtraWidth, screen.frame.width),
            height: Self.expandedHeight
        )
        let panelFrame = NSRect(
            x: screen.frame.midX - panelSize.width / 2,
            y: screen.frame.maxY - panelSize.height,
            width: panelSize.width,
            height: panelSize.height
        )
        super.init(
            contentRect: panelFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        // Click-transparent while collapsed; HoverView flips this on expand.
        // (Pixel-alpha click-through is unreliable with layer-backed SwiftUI
        // content, so the transparent wings would otherwise eat clicks.)
        ignoresMouseEvents = true

        let container = HoverView()
        container.frame = NSRect(origin: .zero, size: panelFrame.size)
        // Collapsed island rect in view coordinates (bottom-left origin).
        container.collapsedRectInView = NSRect(
            x: (panelSize.width - collapsedSize.width) / 2,
            y: panelSize.height - collapsedSize.height,
            width: collapsedSize.width,
            height: collapsedSize.height
        )
        container.onHoverChange = { viewModel.isExpanded = $0 }
        container.isPinned = { [weak viewModel] in viewModel?.isPinned ?? false }
        // Two-finger swipes inside the open island: horizontal switches which
        // player the media card controls, vertical skips tracks.
        container.onScroll = { [weak viewModel] deltaX, deltaY in
            guard let viewModel, viewModel.isExpanded else { return }
            viewModel.media.handleScroll(deltaX: deltaX, deltaY: deltaY)
        }

        let hosting = NSHostingView(rootView: IslandView(
            viewModel: viewModel,
            media: viewModel.media,
            volumeHUD: viewModel.volumeHUD,
            calls: viewModel.calls,
            headsetGuard: viewModel.headsetGuard,
            collapsedSize: collapsedSize,
            expandedSize: panelSize,
            collapsedRadius: Self.collapsedRadius
        ))
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        contentView = container

        setFrame(panelFrame, display: true)
    }

    /// Hover detection. The window ignores mouse events while collapsed (so
    /// the transparent expanded-bounds wings never block clicks); entry is
    /// detected by a global mouseMoved monitor, which sees those events
    /// precisely because they're routed to the apps beneath us. On expand
    /// the window turns interactive and a full-bounds tracking area handles
    /// exit; the global monitor stays on as a belt-and-suspenders collapse
    /// path (e.g. if mouseExited gets lost on a Space switch).
    private final class HoverView: NSView {
        /// Cursor must sit in the notch this long before the island opens,
        /// so slipping through it (e.g. reaching for a browser tab) does
        /// nothing. Collapse is immediate. User-tunable in Settings.
        private static var openDwell: TimeInterval {
            UserDefaults.standard.object(forKey: WidgetKey.dwell) as? Double ?? 0.15
        }

        var collapsedRectInView = NSRect.zero
        var onHoverChange: ((Bool) -> Void)?
        /// While pinned, the island refuses to collapse (and stays clickable).
        var isPinned: (() -> Bool)?
        var onScroll: ((CGFloat, CGFloat) -> Void)?
        private var hovering = false
        private var dwellTimer: Timer?
        // nonisolated(unsafe): touched only on the main thread, but deinit
        // is nonisolated in Swift 6 and needs to remove the monitors.
        private nonisolated(unsafe) var globalMonitor: Any?
        private nonisolated(unsafe) var scrollMonitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, globalMonitor == nil else { return }
            // .leftMouseDragged too, so dragging a file into the notch
            // expands the island for a tray drop.
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkGlobalMouse() }
            }
            // Local monitor sees scroll events before SwiftUI can consume
            // them (an override of scrollWheel never fires when the hosting
            // view swallows the event). Scoped to this panel only.
            scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated {
                    // Skip momentum (fingers already lifted): the swipe must
                    // trigger while touching, or the trackpad haptic is lost.
                    if let self, event.window === self.window, event.momentumPhase.isEmpty {
                        self.onScroll?(event.scrollingDeltaX, event.scrollingDeltaY)
                    }
                }
                return event
            }
        }

        deinit {
            if let globalMonitor {
                NSEvent.removeMonitor(globalMonitor)
            }
            if let scrollMonitor {
                NSEvent.removeMonitor(scrollMonitor)
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeAlways],
                owner: self
            ))
        }

        private func checkGlobalMouse() {
            let inside = cursorInsideTarget()
            if hovering {
                setHover(inside)  // collapse immediately
            } else if inside {
                scheduleOpen()
            } else {
                cancelOpen()
            }
        }

        private func cursorInsideTarget() -> Bool {
            guard let window else { return false }
            // Global coords; +1pt top slop because a cursor pinned to the
            // screen's top edge reports y == maxY, which contains() excludes.
            var target = hovering
                ? window.frame
                : window.convertToScreen(convert(collapsedRectInView, to: nil))
            target.size.height += 1
            return target.contains(NSEvent.mouseLocation)
        }

        private func scheduleOpen() {
            guard dwellTimer == nil else { return }
            dwellTimer = Timer.scheduledTimer(withTimeInterval: Self.openDwell, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.dwellTimer = nil
                    // Re-verify: the cursor may have left without another
                    // mouseMoved reaching us.
                    self.setHover(self.cursorInsideTarget())
                }
            }
        }

        private func cancelOpen() {
            dwellTimer?.invalidate()
            dwellTimer = nil
        }

        // The tracking area covers the full (expanded) bounds and fires even
        // while the window ignores clicks — so entry must be verified against
        // the collapsed rect, never trusted from mouseEntered alone.
        override func mouseEntered(with event: NSEvent) { checkGlobalMouse() }
        override func mouseExited(with event: NSEvent) {
            cancelOpen()
            setHover(false)
        }

        private func setHover(_ hover: Bool) {
            guard hover != hovering else { return }
            // Single collapse gate: every path (exit, global monitor, dwell
            // re-check) funnels through here, so pinning guards them all.
            if !hover, isPinned?() == true { return }
            hovering = hover
            window?.ignoresMouseEvents = !hover
            onHoverChange?(hover)
        }
    }

    /// Collapsed island size: the hardware cutout plus a small overhang so
    /// the shape draws *around* the reserved region and merges with it.
    /// Non-notched displays get a floating capsule instead.
    private static func collapsedSize(on screen: NSScreen) -> NSSize {
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            return NSSize(
                width: screen.frame.width - left.width - right.width + widthOverhang,
                height: screen.safeAreaInsets.top
            )
        }
        return capsuleSize
    }
}
