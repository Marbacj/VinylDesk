import AppKit
import Observation
import SwiftUI

private final class VinylPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    var onPointerEvent: (() -> Void)?
    private var trackingAreaRef: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onPointerEvent?()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onPointerEvent?()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onPointerEvent?()
    }
}

@MainActor
@Observable
public final class NotchMetricsStore {
    public var metrics: ScreenNotchMetrics = .current()

    public func refresh() {
        metrics = .current()
    }
}

@MainActor
public final class WindowDragSession {
    private weak var panel: NSPanel?
    private let settings: AppSettings

    private var isDragging: Bool = false
    private var startMouseLocation: NSPoint = .zero
    private var startWindowOrigin: NSPoint = .zero

    public init(panel: NSPanel, settings: AppSettings) {
        self.panel = panel
        self.settings = settings
    }

    public func handleDragChanged() {
        guard settings.displayMode != .dynamicIsland, !settings.isPositionLocked, let panel else { return }
        let currentMouse = NSEvent.mouseLocation

        if !isDragging {
            isDragging = true
            startMouseLocation = currentMouse
            startWindowOrigin = panel.frame.origin
            return
        }

        let dx = currentMouse.x - startMouseLocation.x
        let dy = currentMouse.y - startMouseLocation.y
        panel.setFrameOrigin(NSPoint(x: startWindowOrigin.x + dx, y: startWindowOrigin.y + dy))
    }

    public func handleDragEnded() {
        guard isDragging, let panel else { return }
        isDragging = false
        let frame = panel.frame
        settings.savedWindowTopLeft = CGPoint(x: frame.minX, y: frame.maxY)
    }
}

@MainActor
public final class FloatingPanelController: NSObject, NSWindowDelegate {
    private let settings: AppSettings
    private let bridge: AppleMusicBridge
    private let todoStore: TodoStore
    private let panel: VinylPanel
    private let dragSession: WindowDragSession
    private let notchStore = NotchMetricsStore()
    private let islandHoverStore = IslandHoverStore()
    private var mouseMonitors: [Any] = []
    private var islandWatchdogTimer: Timer?
    private var hostingView: FirstMouseHostingView<WidgetRootView>?

    private var isProgrammaticFrameUpdate: Bool = false
    private var isCurrentlyShown: Bool = false
    private var visibilityGeneration: Int = 0
    private var lastDisplayMode: DisplayMode
    private var lastDesktopContentSize: CGSize = CGSize(width: 280, height: 200)

    private var isDynamicIslandExpanded: Bool = false
    private var screenObserver: NSObjectProtocol?

    public var onIslandInteractionChanged: (() -> Void)?

    public var isDynamicIslandActiveOrExpanded: Bool {
        isDynamicIslandExpanded
    }

    public init(settings: AppSettings, bridge: AppleMusicBridge, todoStore: TodoStore) {
        self.settings = settings
        self.bridge = bridge
        self.todoStore = todoStore
        self.lastDisplayMode = settings.displayMode

        let initialRect = NSRect(x: 80, y: 80, width: 280, height: 200)
        self.panel = VinylPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.dragSession = WindowDragSession(panel: self.panel, settings: settings)

        super.init()

        configurePanel()
        setupContentView()
        observeScreenChanges()
        installIslandMouseTracking()
        applySettings()

        if settings.displayMode == .dynamicIsland {
            positionDynamicIslandCanvas()
            updateIslandMouseHitTesting()
        } else {
            restoreOrDefaultPosition(for: initialRect.size)
        }
    }

    private func configurePanel() {
        panel.delegate = self
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovable = true
        panel.isMovableByWindowBackground = false
        panel.acceptsMouseMovedEvents = true
        panel.ignoresMouseEvents = false
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
    }

    private func setupContentView() {
        let rootView = WidgetRootView(
            bridge: bridge,
            settings: settings,
            todoStore: todoStore,
            dragSession: dragSession,
            notchStore: notchStore,
            islandHoverStore: islandHoverStore,
            onContentSizeChange: { [weak self] newSize in
                self?.updateDesktopContentSize(newSize)
            },
            onDynamicIslandExpansionChange: { [weak self] expanded in
                self?.handleDynamicIslandExpansion(expanded)
            }
        )
        let hosting = FirstMouseHostingView(rootView: rootView)
        hosting.onPointerEvent = { [weak self] in
            self?.updateIslandMouseHitTesting()
        }
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hosting
        self.hostingView = hosting
    }

    private func observeScreenChanges() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.notchStore.refresh()
                if self.settings.displayMode == .dynamicIsland {
                    self.positionDynamicIslandCanvas()
                    self.updateIslandMouseHitTesting()
                }
            }
        }
    }

    public func applySettings() {
        let previousMode = lastDisplayMode
        let currentMode = settings.displayMode
        lastDisplayMode = currentMode

        if currentMode == .dynamicIsland {
            notchStore.refresh()
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

            if previousMode != .dynamicIsland {
                isDynamicIslandExpanded = false
                islandHoverStore.suppressExpandUntilExit = false
            }
            positionDynamicIslandCanvas()

            if isCurrentlyShown && !panel.isVisible {
                panel.orderFrontRegardless()
            }
            updateIslandMouseHitTesting()
            return
        }

        // Non-island desktop/floating modes (Vinyl & Minimal Card)
        stopIslandWatchdog()
        isDynamicIslandExpanded = false
        panel.ignoresMouseEvents = false
        islandHoverStore.isHovering = false
        islandHoverStore.suppressExpandUntilExit = false

        switch settings.windowLayer {
        case .desktop:
            let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
            panel.level = NSWindow.Level(rawValue: desktopLevel)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        case .floating:
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            if isCurrentlyShown {
                panel.orderFrontRegardless()
            }
        }

        if previousMode == .dynamicIsland {
            restoreOrDefaultPosition(for: lastDesktopContentSize)
        }
    }

    public func setVisible(_ visible: Bool) {
        guard visible != isCurrentlyShown else { return }
        isCurrentlyShown = visible
        visibilityGeneration += 1
        let gen = visibilityGeneration

        if visible {
            if settings.displayMode == .dynamicIsland {
                notchStore.refresh()
                positionDynamicIslandCanvas()
                panel.orderFrontRegardless()
                updateIslandMouseHitTesting()
            } else if settings.windowLayer == .floating {
                panel.orderFrontRegardless()
            } else {
                panel.orderFront(nil)
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.28
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1.0
            }
        } else {
            updateIslandMouseHitTesting()
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.30
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                panel.animator().alphaValue = 0.0
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.visibilityGeneration == gen, !self.isCurrentlyShown else { return }
                    self.panel.orderOut(nil)
                }
            })
        }
    }

    public func resetPosition() {
        if settings.displayMode == .dynamicIsland {
            notchStore.refresh()
            positionDynamicIslandCanvas()
            updateIslandMouseHitTesting()
            return
        }
        settings.savedWindowTopLeft = nil
        restoreOrDefaultPosition(for: panel.frame.size)
    }

    // MARK: - Dynamic Island Frame Management

    private func handleDynamicIslandExpansion(_ expanded: Bool) {
        guard settings.displayMode == .dynamicIsland else { return }
        isDynamicIslandExpanded = expanded
        if !expanded {
            panel.makeFirstResponder(nil)
            panel.resignKey()
        }
        updateIslandMouseHitTesting()
        onIslandInteractionChanged?()
    }

    // MARK: - Dynamic Island Click-Through & Pointer Tracking

    private func installIslandMouseTracking() {
        let moveMask: NSEvent.EventTypeMask = [
            .mouseMoved,
            .leftMouseDragged,
            .rightMouseDragged,
            .leftMouseUp,
            .rightMouseUp
        ]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: moveMask, handler: { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateIslandMouseHitTesting()
            }
        }) {
            mouseMonitors.append(global)
        }
        if let globalClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleGlobalClickOutside()
            }
        }) {
            mouseMonitors.append(globalClicks)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: moveMask, handler: { [weak self] event in
            Task { @MainActor [weak self] in
                self?.updateIslandMouseHitTesting()
            }
            return event
        }) {
            mouseMonitors.append(local)
        }
    }

    private func handleGlobalClickOutside() {
        guard settings.displayMode == .dynamicIsland, isCurrentlyShown else { return }
        if !islandHoverStore.isHovering {
            if todoStore.isEditingInput || todoStore.isSummoned {
                todoStore.isEditingInput = false
                todoStore.isSummoned = false
                panel.makeFirstResponder(nil)
                panel.resignKey()
            }
            updateIslandMouseHitTesting()
            onIslandInteractionChanged?()
        }
    }

    private func startIslandWatchdogIfNeeded() {
        guard islandWatchdogTimer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 12.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateIslandMouseHitTesting()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        islandWatchdogTimer = t
    }

    private func stopIslandWatchdog() {
        islandWatchdogTimer?.invalidate()
        islandWatchdogTimer = nil
    }

    private func updateIslandMouseHitTesting() {
        guard settings.displayMode == .dynamicIsland else {
            stopIslandWatchdog()
            return
        }

        guard isCurrentlyShown else {
            if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
            if islandHoverStore.isHovering { islandHoverStore.isHovering = false }
            islandHoverStore.suppressExpandUntilExit = false
            stopIslandWatchdog()
            return
        }

        // Never interrupt an active click or timeline scrub drag that started inside the island.
        if NSEvent.pressedMouseButtons != 0, !panel.ignoresMouseEvents {
            return
        }

        let metrics = notchStore.metrics
        let hasMusic = bridge.shouldShowWidget
        let hasLyric = hasMusic && settings.showLyrics && bridge.currentLyricLine != nil
        let hasTranslation = hasLyric && settings.showBilingualLyrics && (bridge.currentLyricLine?.translation?.isEmpty == false)
        let state = IslandContentState(
            hasMusic: hasMusic,
            hasLyric: hasLyric,
            hasTranslation: hasTranslation,
            todoRowCount: todoStore.displayItems.count,
            incompleteTodoCount: todoStore.incompleteCount
        )
        let body = DynamicIslandLayout.bodyRect(
            metrics: metrics,
            expanded: isDynamicIslandExpanded,
            state: state
        )

        // Hysteresis tolerance prevents edge chatter during collapsed hover micro-swell and rounded corners.
        let toleranceX: CGFloat = isDynamicIslandExpanded ? 6 : (islandHoverStore.isHovering ? 7 : 0)
        let toleranceY: CGFloat = isDynamicIslandExpanded ? 6 : (islandHoverStore.isHovering ? 3 : 0)
        let mouse = NSEvent.mouseLocation
        let rawInside = mouse.x >= body.minX - toleranceX
            && mouse.x <= body.maxX + toleranceX
            && mouse.y >= body.minY - toleranceY
            && mouse.y <= metrics.screenFrame.maxY + 2

        if !rawInside, islandHoverStore.suppressExpandUntilExit {
            islandHoverStore.suppressExpandUntilExit = false
        }

        // If the user explicitly clicked the collapse chevron, pass clicks straight through immediately
        // even while the cursor is still resting where the expanded island just was.
        let shouldCaptureMouse = (rawInside && !islandHoverStore.suppressExpandUntilExit)

        if panel.ignoresMouseEvents == shouldCaptureMouse {
            panel.ignoresMouseEvents = !shouldCaptureMouse
        }
        if islandHoverStore.isHovering != rawInside {
            islandHoverStore.isHovering = rawInside
        }

        if rawInside || isDynamicIslandExpanded {
            startIslandWatchdogIfNeeded()
        } else {
            stopIslandWatchdog()
        }
    }

    /// Allocates a constant, generous top-center canvas once per screen configuration so SwiftUI
    /// springs and morphs run purely on CoreAnimation/Metal with zero AppKit `setFrame` jitter.
    private func positionDynamicIslandCanvas() {
        let metrics = notchStore.metrics
        let screenFrame = metrics.screenFrame
        let maxExpanded = DynamicIslandLayout.expandedSize(
            metrics: metrics,
            state: IslandContentState(
                hasMusic: true,
                hasLyric: true,
                hasTranslation: true,
                todoRowCount: 5,
                incompleteTodoCount: 5
            )
        )

        let width = max(maxExpanded.width + 72, 488)
        let height = maxExpanded.height + 56
        let originX = round(screenFrame.midX - width / 2)
        let originY = screenFrame.maxY - height
        let targetFrame = NSRect(x: originX, y: originY, width: width, height: height)

        let current = panel.frame
        guard abs(current.origin.x - targetFrame.origin.x) > 0.5
            || abs(current.origin.y - targetFrame.origin.y) > 0.5
            || abs(current.size.width - targetFrame.size.width) > 0.5
            || abs(current.size.height - targetFrame.size.height) > 0.5 else {
            return
        }

        isProgrammaticFrameUpdate = true
        panel.setFrame(targetFrame, display: true, animate: false)
        isProgrammaticFrameUpdate = false
    }

    // MARK: - Desktop / Floating Frame Management

    private func updateDesktopContentSize(_ newSize: CGSize) {
        guard settings.displayMode != .dynamicIsland else { return }
        guard newSize.width > 10, newSize.height > 10 else { return }
        let roundedSize = CGSize(width: ceil(newSize.width), height: ceil(newSize.height))
        guard abs(roundedSize.width - lastDesktopContentSize.width) > 0.5 ||
              abs(roundedSize.height - lastDesktopContentSize.height) > 0.5 else {
            return
        }
        lastDesktopContentSize = roundedSize

        // Anchor top-left corner so expanding lyrics or toggling modes never drifts downward.
        let currentFrame = panel.frame
        let topLeft = CGPoint(x: currentFrame.minX, y: currentFrame.maxY)
        let targetOrigin = CGPoint(x: topLeft.x, y: topLeft.y - roundedSize.height)
        let clampedOrigin = clampOrigin(targetOrigin, for: roundedSize)

        isProgrammaticFrameUpdate = true
        panel.setFrame(NSRect(origin: clampedOrigin, size: roundedSize), display: true, animate: false)
        isProgrammaticFrameUpdate = false
    }

    private func restoreOrDefaultPosition(for size: CGSize) {
        isProgrammaticFrameUpdate = true
        defer { isProgrammaticFrameUpdate = false }

        if let savedTopLeft = settings.savedWindowTopLeft {
            let origin = CGPoint(x: savedTopLeft.x, y: savedTopLeft.y - size.height)
            let clamped = clampOrigin(origin, for: size)
            panel.setFrame(NSRect(origin: clamped, size: size), display: true)
        } else if let screen = NSScreen.main ?? NSScreen.screens.first {
            let visible = screen.visibleFrame
            let x = visible.minX + 36
            let y = visible.minY + 42
            panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
            settings.savedWindowTopLeft = CGPoint(x: x, y: y + size.height)
        }
    }

    private func clampOrigin(_ origin: CGPoint, for size: CGSize) -> CGPoint {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return origin }

        let targetCenter = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        let screen = screens.first { $0.frame.contains(targetCenter) } ?? NSScreen.main ?? screens[0]
        let bounds = screen.visibleFrame

        let minX = bounds.minX - 12
        let maxX = max(minX, bounds.maxX - size.width + 12)
        let minY = bounds.minY - 12
        let maxY = max(minY, bounds.maxY - size.height + 12)

        return CGPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
    }

    // MARK: - NSWindowDelegate

    public func windowDidMove(_ notification: Notification) {
        guard !isProgrammaticFrameUpdate, settings.displayMode != .dynamicIsland else { return }
        let frame = panel.frame
        settings.savedWindowTopLeft = CGPoint(x: frame.minX, y: frame.maxY)
    }
}
