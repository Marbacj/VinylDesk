import AppKit
import Observation
import SwiftUI

@MainActor
public final class AppCoordinator {
    public let settings: AppSettings
    public let bridge: AppleMusicBridge
    public let todoStore: TodoStore
    public let loginItemManager: LoginItemManager
    public let panelController: FloatingPanelController

    private var isObserving: Bool = false

    public init() {
        let settings = AppSettings()
        let bridge = AppleMusicBridge(settings: settings)
        let todoStore = TodoStore()
        let loginItemManager = LoginItemManager()
        let panelController = FloatingPanelController(
            settings: settings,
            bridge: bridge,
            todoStore: todoStore
        )

        self.settings = settings
        self.bridge = bridge
        self.todoStore = todoStore
        self.loginItemManager = loginItemManager
        self.panelController = panelController

        panelController.onIslandInteractionChanged = { [weak self] in
            self?.syncPanelState()
        }
    }

    public func start() {
        NSApp.setActivationPolicy(.accessory)
        bridge.start()
        syncPanelState()
        startObservationLoop()
    }

    public func stop() {
        isObserving = false
        bridge.stop()
    }

    private func startObservationLoop() {
        guard !isObserving else { return }
        isObserving = true
        observeChanges()
    }

    private func observeChanges() {
        guard isObserving else { return }
        withObservationTracking {
            _ = settings.displayMode
            _ = settings.windowLayer
            _ = settings.isPositionLocked
            _ = settings.showLyrics
            _ = settings.showBilingualLyrics
            _ = bridge.shouldShowWidget
            _ = bridge.currentLyricLine
            _ = todoStore.incompleteCount
            _ = todoStore.displayItems.count
            _ = todoStore.isSummoned
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isObserving else { return }
                self.syncPanelState()
                self.observeChanges()
            }
        }
    }

    private func syncPanelState() {
        panelController.applySettings()

        let shouldShow: Bool
        if settings.displayMode == .dynamicIsland {
            // Show Dynamic Island whenever Music is playing/paused OR incomplete Todos exist,
            // plus stay alive while the user is actively interacting / summoning input.
            shouldShow = bridge.shouldShowWidget
                || todoStore.incompleteCount > 0
                || todoStore.isSummoned
                || panelController.isDynamicIslandActiveOrExpanded
        } else {
            shouldShow = bridge.shouldShowWidget
        }
        panelController.setVisible(shouldShow)
    }
}

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    public let coordinator = AppCoordinator()

    public func applicationDidFinishLaunching(_ notification: Notification) {
        coordinator.start()
    }

    public func applicationWillTerminate(_ notification: Notification) {
        coordinator.stop()
    }
}
