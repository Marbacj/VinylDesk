import AppKit
import Observation
import SwiftUI

public struct ScreenNotchMetrics: Equatable, Sendable {
    public let screenFrame: CGRect
    public let hasHardwareNotch: Bool
    public let notchWidth: CGFloat
    public let notchHeight: CGFloat

    public static func current(for screen: NSScreen? = nil) -> ScreenNotchMetrics {
        let targetScreen = screen
            ?? NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let targetScreen else {
            return ScreenNotchMetrics(
                screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                hasHardwareNotch: false,
                notchWidth: 185,
                notchHeight: 32
            )
        }

        let topInset = targetScreen.safeAreaInsets.top
        let menuBarDelta = max(0, targetScreen.frame.maxY - targetScreen.visibleFrame.maxY)

        if topInset > 0,
           let leftArea = targetScreen.auxiliaryTopLeftArea,
           let rightArea = targetScreen.auxiliaryTopRightArea {
            let computedNotchWidth = max(140, targetScreen.frame.width - leftArea.width - rightArea.width)
            let computedNotchHeight = max(topInset, max(leftArea.height, rightArea.height), min(menuBarDelta, topInset + 2))
            return ScreenNotchMetrics(
                screenFrame: targetScreen.frame,
                hasHardwareNotch: true,
                notchWidth: computedNotchWidth,
                notchHeight: computedNotchHeight
            )
        }

        let menuBarHeight = menuBarDelta > 0 ? min(36, max(24, menuBarDelta)) : 30
        return ScreenNotchMetrics(
            screenFrame: targetScreen.frame,
            hasHardwareNotch: false,
            notchWidth: 164,
            notchHeight: menuBarHeight
        )
    }
}

/// Apple-style continuous-curvature Dynamic Island silhouette:
/// tangent-matched concave top bezel ears + squircle-shoulder cubic bottom corners.
struct DynamicIslandShape: Shape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let topR = max(0, min(topCornerRadius, rect.height / 2, rect.width / 4))
        let innerWidth = max(0, rect.width - topR * 2)
        let botR = max(0, min(bottomCornerRadius, rect.height - topR, innerWidth / 2))

        let leftWall = rect.minX + topR
        let rightWall = rect.maxX - topR

        var path = Path()
        // Outer top-left ear tip flush with the screen bezel
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))

        // Smooth cubic concave fillet from top bezel into left vertical wall
        path.addCurve(
            to: CGPoint(x: leftWall, y: rect.minY + topR),
            control1: CGPoint(x: rect.minX + topR * 0.56, y: rect.minY),
            control2: CGPoint(x: leftWall, y: rect.minY + topR * 0.44)
        )

        // Left vertical edge
        path.addLine(to: CGPoint(x: leftWall, y: rect.maxY - botR))

        // Continuous-curvature squircle bottom-left corner
        path.addCurve(
            to: CGPoint(x: leftWall + botR, y: rect.maxY),
            control1: CGPoint(x: leftWall, y: rect.maxY - botR * 0.34),
            control2: CGPoint(x: leftWall + botR * 0.34, y: rect.maxY)
        )

        // Bottom horizontal edge
        path.addLine(to: CGPoint(x: rightWall - botR, y: rect.maxY))

        // Continuous-curvature squircle bottom-right corner
        path.addCurve(
            to: CGPoint(x: rightWall, y: rect.maxY - botR),
            control1: CGPoint(x: rightWall - botR * 0.34, y: rect.maxY),
            control2: CGPoint(x: rightWall, y: rect.maxY - botR * 0.34)
        )

        // Right vertical edge
        path.addLine(to: CGPoint(x: rightWall, y: rect.minY + topR))

        // Smooth cubic concave fillet from right vertical wall back into top bezel
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control1: CGPoint(x: rightWall, y: rect.minY + topR * 0.44),
            control2: CGPoint(x: rect.maxX - topR * 0.56, y: rect.minY)
        )

        path.closeSubpath()
        return path
    }
}

/// Smooth 4-bar audio visualizer that animates gently while playing and rests at 0% CPU when paused.
private struct AudioWaveformView: View {
    let isPlaying: Bool
    let tint: Color
    let height: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !isPlaying)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2.0) {
                ForEach(0..<4, id: \.self) { index in
                    let phase = Double(index) * 1.15
                    let wave = isPlaying
                        ? (0.28 + 0.72 * abs(sin(t * (3.6 + Double(index) * 0.55) + phase)))
                        : 0.22
                    Capsule(style: .continuous)
                        .fill(tint.opacity(isPlaying ? 0.92 : 0.45))
                        .frame(width: 2.2, height: max(3.0, height * CGFloat(wave)))
                }
            }
            .frame(height: height, alignment: .center)
            .animation(.easeInOut(duration: 0.25), value: isPlaying)
        }
    }
}

/// Balanced collapsed-wing indicator when both Music and Todos are active:
/// two cover-tinted acoustic bars gently pulsing on either side of the crisp Todo count (`╻ 3 ╽`)
/// inside a whisper-soft glass pill — zero extra wing width, calm visual hierarchy.
private struct RhythmicTodoBadgeView: View {
    let count: Int
    let isPlaying: Bool
    let tint: Color

    private var countLabel: String {
        count > 9 ? "9+" : "\(max(0, count))"
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !isPlaying)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let leftWave = isPlaying ? (0.30 + 0.70 * abs(sin(t * 2.9))) : 0.28
            let rightWave = isPlaying ? (0.30 + 0.70 * abs(sin(t * 3.3 + 1.85))) : 0.28

            HStack(spacing: 2.2) {
                Capsule(style: .continuous)
                    .fill(tint.opacity(isPlaying ? 0.95 : 0.48))
                    .frame(width: 2.0, height: max(3.0, 10.5 * CGFloat(leftWave)))

                Text(countLabel)
                    .font(.system(size: count > 9 ? 8.5 : 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.95))
                    .contentTransition(.numericText())
                    .fixedSize()

                Capsule(style: .continuous)
                    .fill(tint.opacity(isPlaying ? 0.95 : 0.48))
                    .frame(width: 2.0, height: max(3.0, 10.5 * CGFloat(rightWave)))
            }
            .padding(.horizontal, 3.5)
            .frame(minWidth: 20, maxHeight: 15.5)
            .background(
                Capsule(style: .continuous)
                    .fill(tint.opacity(isPlaying ? 0.16 : 0.10))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(tint.opacity(isPlaying ? 0.38 : 0.22), lineWidth: 0.55)
            )
            .animation(.easeInOut(duration: 0.25), value: isPlaying)
            .animation(.spring(response: 0.32, dampingFraction: 0.82), value: count)
        }
    }
}

public struct IslandContentState: Equatable, Sendable {
    public var hasMusic: Bool
    public var hasLyric: Bool
    public var hasTranslation: Bool
    public var todoRowCount: Int
    public var incompleteTodoCount: Int

    public init(
        hasMusic: Bool = true,
        hasLyric: Bool = false,
        hasTranslation: Bool = false,
        todoRowCount: Int = 0,
        incompleteTodoCount: Int = 0
    ) {
        self.hasMusic = hasMusic
        self.hasLyric = hasLyric
        self.hasTranslation = hasTranslation
        self.todoRowCount = todoRowCount
        self.incompleteTodoCount = incompleteTodoCount
    }
}

/// Single source of truth for the visible island geometry, shared by the SwiftUI view and
/// `FloatingPanelController` (for precise click-through outside the island body).
enum DynamicIslandLayout {
    static func expandedTopPadding(metrics: ScreenNotchMetrics) -> CGFloat {
        // Always clear the hardware camera housing / macOS top menu bar before rendering interactive rows.
        metrics.hasHardwareNotch ? (metrics.notchHeight + 6) : 16
    }

    static func todoListAreaHeight(totalCount: Int, maxVisibleRows: Int) -> CGFloat {
        guard totalCount > 0 else { return 22 }
        let visible = min(totalCount, maxVisibleRows)
        return CGFloat(visible) * 26 + CGFloat(max(0, visible - 1)) * 3
    }

    static func collapsedSize(
        metrics: ScreenNotchMetrics,
        hasMusic: Bool = true,
        incompleteTodoCount: Int = 0
    ) -> CGSize {
        // Keep collapsed width strictly constant and compact regardless of Todo count so the right
        // wing never encroaches on macOS 26/27's native menu-bar expand chevron next to the notch.
        let width: CGFloat = metrics.hasHardwareNotch ? (metrics.notchWidth + 74) : 218
        let height: CGFloat = max(24, metrics.notchHeight)
        return CGSize(width: width, height: height)
    }

    static func expandedSize(metrics: ScreenNotchMetrics, state: IslandContentState) -> CGSize {
        let topPadding = expandedTopPadding(metrics: metrics)
        let maxVisibleTodos = state.hasMusic ? 4 : 5
        let listHeight = todoListAreaHeight(totalCount: state.todoRowCount, maxVisibleRows: maxVisibleTodos)
        // Todo block: 20 (header) + 6 + listHeight + 7 + 30 (input) = 63 + listHeight
        let todoBlockHeight: CGFloat = 63 + listHeight

        let totalHeight: CGFloat
        if state.hasMusic {
            // Music block: 46 (row1) + 8 + 14 (timeline) + optional lyric (22 or 36)
            let lyricExtra: CGFloat = state.hasLyric ? (state.hasTranslation ? 36 : 22) : 0
            let musicBlockHeight: CGFloat = 68 + lyricExtra
            let dividerBlock: CGFloat = 19
            totalHeight = topPadding + musicBlockHeight + dividerBlock + todoBlockHeight + 14
        } else {
            totalHeight = topPadding + todoBlockHeight + 14
        }

        return CGSize(
            width: max(408, metrics.notchWidth + 216),
            height: totalHeight
        )
    }

    /// Screen-space rect (AppKit coordinates, origin bottom-left) of the visible black island body.
    static func bodyRect(
        metrics: ScreenNotchMetrics,
        expanded: Bool,
        state: IslandContentState
    ) -> CGRect {
        let size = expanded
            ? expandedSize(metrics: metrics, state: state)
            : collapsedSize(
                metrics: metrics,
                hasMusic: state.hasMusic,
                incompleteTodoCount: state.incompleteTodoCount
            )
        let screen = metrics.screenFrame
        return CGRect(
            x: round(screen.midX - size.width / 2),
            y: screen.maxY - size.height,
            width: size.width,
            height: size.height
        )
    }
}

/// Hover state for the island, driven by `FloatingPanelController`'s cursor tracking
/// so transparent regions around/below the island remain 100% click-through.
@MainActor
@Observable
public final class IslandHoverStore {
    public var isHovering: Bool = false
    /// Set when the user explicitly clicks the collapse chevron; prevents re-expanding until the cursor leaves.
    public var suppressExpandUntilExit: Bool = false
}

struct DynamicIslandView: View {
    let bridge: AppleMusicBridge
    let settings: AppSettings
    let todoStore: TodoStore
    let metrics: ScreenNotchMetrics
    let hoverStore: IslandHoverStore
    let onExpansionChange: (Bool) -> Void
    let onSelectMode: (DisplayMode) -> Void

    @State private var isExpanded: Bool = false
    @State private var isAnticipating: Bool = false
    @State private var isDraggingBar: Bool = false
    @State private var collapseWorkItem: DispatchWorkItem?

    // Apple Fluid Interface spring presets
    private static let expandSpring = Animation.spring(response: 0.46, dampingFraction: 0.78, blendDuration: 0.14)
    private static let collapseSpring = Animation.spring(response: 0.36, dampingFraction: 0.89, blendDuration: 0.12)
    private static let anticipationSpring = Animation.spring(response: 0.25, dampingFraction: 0.74, blendDuration: 0.08)

    private var hasMusic: Bool { bridge.shouldShowWidget }
    private var isPlaying: Bool { hasMusic && bridge.playbackStatus == .playing }
    private var hasActiveLyric: Bool { hasMusic && settings.showLyrics && bridge.currentLyricLine != nil }
    private var hasTranslation: Bool {
        hasActiveLyric && settings.showBilingualLyrics && (bridge.currentLyricLine?.translation?.isEmpty == false)
    }

    private var contentState: IslandContentState {
        IslandContentState(
            hasMusic: hasMusic,
            hasLyric: hasActiveLyric,
            hasTranslation: hasTranslation,
            todoRowCount: todoStore.displayItems.count,
            incompleteTodoCount: todoStore.incompleteCount
        )
    }

    private var accentColor: Color {
        if hasMusic, let nsColor = bridge.ambientColor {
            return Color(nsColor: nsColor)
        }
        return Color(red: 0.98, green: 0.36, blue: 0.44)
    }

    private var topEarRadius: CGFloat {
        isExpanded ? 14 : (isAnticipating ? 9 : 7.5)
    }

    private var bottomCornerRadius: CGFloat {
        isExpanded ? 26 : (isAnticipating ? 14 : 12)
    }

    private var collapsedSize: CGSize {
        DynamicIslandLayout.collapsedSize(
            metrics: metrics,
            hasMusic: hasMusic,
            incompleteTodoCount: todoStore.incompleteCount
        )
    }

    private var expandedSize: CGSize {
        DynamicIslandLayout.expandedSize(metrics: metrics, state: contentState)
    }

    private var currentWidth: CGFloat {
        isExpanded ? expandedSize.width : (collapsedSize.width + (isAnticipating ? 14 : 0))
    }

    private var currentHeight: CGFloat {
        isExpanded ? expandedSize.height : (collapsedSize.height + (isAnticipating ? 2.5 : 0))
    }

    private var expandedTopPad: CGFloat {
        DynamicIslandLayout.expandedTopPadding(metrics: metrics)
    }

    var body: some View {
        let islandShape = DynamicIslandShape(
            topCornerRadius: topEarRadius,
            bottomCornerRadius: bottomCornerRadius
        )

        VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                // 1. Solid OLED-black liquid shell fused seamlessly into the top screen bezel
                islandShape
                    .fill(.black)
                    .shadow(
                        color: .black.opacity(isExpanded ? 0.50 : (isAnticipating ? 0.32 : 0.22)),
                        radius: isExpanded ? 22 : (isAnticipating ? 9 : 5),
                        x: 0,
                        y: isExpanded ? 11 : 3
                    )

                // 2. Clipped interior: ambient bloom + persistent morphing anchors + liquid-blur details
                ZStack(alignment: .topLeading) {
                    RadialGradient(
                        colors: [
                            accentColor.opacity(isExpanded ? 0.24 : (isAnticipating ? 0.10 : 0.0)),
                            accentColor.opacity(isExpanded ? 0.05 : 0.0),
                            .clear
                        ],
                        center: .topLeading,
                        startRadius: 8,
                        endRadius: max(220, currentWidth * 0.80)
                    )
                    .allowsHitTesting(false)

                    // Non-notch collapsed center text (track title or top Todo)
                    if !metrics.hasHardwareNotch {
                        collapsedCenterTitle
                    }

                    // Expanded player + Todo stack (un-blurs and glides down out of the notch)
                    expandedDetailsLayer

                    // Persistent morphing left badge (Album Artwork when music active, Checklist badge otherwise)
                    morphingPrimaryBadgeLayer

                    // Persistent morphing right cluster (Waveform + optional Todo count pill)
                    morphingRightClusterLayer
                }
                .frame(width: currentWidth, height: currentHeight, alignment: .topLeading)
                .clipShape(islandShape)

                // 3. Delicate glass rim highlight (invisible at y=0 so top edge melts into black bezel)
                islandShape
                    .stroke(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: .white.opacity(isExpanded ? 0.07 : 0.03), location: 0.18),
                                .init(color: .white.opacity(isExpanded ? 0.17 : (isAnticipating ? 0.12 : 0.07)), location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.7
                    )
                    .allowsHitTesting(false)
            }
            .frame(width: currentWidth, height: currentHeight, alignment: .top)
            .contentShape(Rectangle())
            .onChange(of: hoverStore.isHovering) { _, hovering in
                handleHoverChange(hovering)
            }
            .onChange(of: todoStore.summonToken) { _, _ in
                expandImmediately()
            }
            .onChange(of: todoStore.isSummoned) { _, summoned in
                if !summoned && !hoverStore.isHovering && !todoStore.hasUnsavedDraft {
                    handleHoverChange(false)
                }
            }

            // Floating cinema subtitle below collapsed notch when Music + Lyrics are active
            if !isExpanded, hasActiveLyric, let line = bridge.currentLyricLine {
                LyricsOverlayView(
                    line: line,
                    showTranslation: settings.showBilingualLyrics,
                    style: .vinylFloating,
                    fontStyle: settings.fontStyle,
                    textEffect: settings.textEffect,
                    ambientColor: bridge.ambientColor,
                    scale: 0.92
                )
                .frame(maxWidth: max(collapsedSize.width + 80, 340))
                .offset(y: isAnticipating ? 1.5 : 0)
                .transition(
                    .asymmetric(
                        insertion: .opacity.combined(with: .offset(y: -6)).combined(with: .scale(scale: 0.95, anchor: .top)),
                        removal: .opacity.combined(with: .offset(y: -10)).combined(with: .scale(scale: 0.92, anchor: .top))
                    )
                )
                .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.36, dampingFraction: 0.86), value: contentState)
        .onAppear {
            if todoStore.isSummoned {
                expandImmediately()
            }
        }
        .onDisappear {
            collapseWorkItem?.cancel()
            collapseWorkItem = nil
        }
    }

    // MARK: - Persistent Continuous-Morphing Anchors

    @ViewBuilder
    private var morphingPrimaryBadgeLayer: some View {
        if hasMusic {
            let heroSlot: CGFloat = 46
            let expandedArtSize: CGFloat = isPlaying ? 46 : 43
            let collapsedArtSize: CGFloat = isAnticipating ? 18.8 : 17.5
            let artSize: CGFloat = isExpanded ? expandedArtSize : collapsedArtSize

            let artX: CGFloat = isExpanded
                ? (topEarRadius + 16 + (heroSlot - expandedArtSize) / 2)
                : (topEarRadius + 6)
            let artY: CGFloat = isExpanded
                ? (expandedTopPad + (heroSlot - expandedArtSize) / 2)
                : ((currentHeight - collapsedArtSize) / 2)
            let corner: CGFloat = isExpanded ? (isPlaying ? 11 : 10) : (isAnticipating ? 5.0 : 4.5)

            Group {
                if let artwork = bridge.artwork {
                    Image(nsImage: artwork)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    PlaceholderArtworkView(iconSize: isExpanded ? 19 : 9)
                }
            }
            .frame(width: artSize, height: artSize)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(.white.opacity(isExpanded ? 0.16 : 0.20), lineWidth: 0.55)
            )
            .shadow(
                color: accentColor.opacity(isExpanded ? (isPlaying ? 0.38 : 0.18) : 0.0),
                radius: isExpanded ? 10 : 2,
                x: 0,
                y: isExpanded ? 4 : 0
            )
            .offset(x: artX, y: artY)
            .animation(.spring(response: 0.45, dampingFraction: 0.78), value: isPlaying)
            .allowsHitTesting(isExpanded)
            .onTapGesture {
                if isExpanded {
                    bridge.openAppleMusic()
                }
            }
        } else {
            // Pure Todo mode: glowing checklist badge glides from left notch wing into Todo header
            let badgeSize: CGFloat = isExpanded ? 20 : (isAnticipating ? 18.5 : 17.5)
            let badgeX: CGFloat = isExpanded ? (topEarRadius + 16) : (topEarRadius + 6)
            let badgeY: CGFloat = isExpanded ? expandedTopPad : ((currentHeight - badgeSize) / 2)

            ZStack {
                RoundedRectangle(cornerRadius: isExpanded ? 6 : 5, style: .continuous)
                    .fill(accentColor.opacity(isExpanded ? 0.22 : 0.24))
                RoundedRectangle(cornerRadius: isExpanded ? 6 : 5, style: .continuous)
                    .strokeBorder(accentColor.opacity(0.50), lineWidth: 0.6)
                Image(systemName: "checklist")
                    .font(.system(size: isExpanded ? 10.5 : 9.2, weight: .semibold))
                    .foregroundStyle(accentColor)
            }
            .frame(width: badgeSize, height: badgeSize)
            .offset(x: badgeX, y: badgeY)
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var morphingRightClusterLayer: some View {
        if hasMusic {
            let showFusedRhythmTodo = !isExpanded && todoStore.incompleteCount > 0
            let slotWidth: CGFloat = 20
            let slotHeight: CGFloat = isExpanded ? 15 : 15.5
            let rightX: CGFloat = isExpanded
                ? (currentWidth - (topEarRadius + 16) - slotWidth)
                : (currentWidth - (topEarRadius + 6) - slotWidth)
            let rightY: CGFloat = isExpanded
                ? (expandedTopPad + 2)
                : ((currentHeight - slotHeight) / 2)

            ZStack {
                if showFusedRhythmTodo {
                    RhythmicTodoBadgeView(
                        count: todoStore.incompleteCount,
                        isPlaying: isPlaying,
                        tint: accentColor
                    )
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                } else {
                    AudioWaveformView(
                        isPlaying: isPlaying,
                        tint: accentColor,
                        height: isExpanded ? 15 : (isAnticipating ? 14 : 13)
                    )
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
            .frame(width: slotWidth, height: slotHeight, alignment: .center)
            .offset(x: rightX, y: rightY)
            .allowsHitTesting(false)
        } else {
            // Pure Todo mode: calm frosted count pill in the compact right wing
            let pillWidth: CGFloat = 20
            let pillHeight: CGFloat = 15.5
            let rightX: CGFloat = currentWidth - (topEarRadius + 6) - pillWidth
            let rightY: CGFloat = (currentHeight - pillHeight) / 2
            let count = max(0, todoStore.incompleteCount)

            Text(count > 9 ? "9+" : "\(count)")
                .font(.system(size: count > 9 ? 8.5 : 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.95))
                .contentTransition(.numericText())
                .frame(width: pillWidth, height: pillHeight)
                .background(accentColor.opacity(0.20), in: Capsule(style: .continuous))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(accentColor.opacity(0.45), lineWidth: 0.55)
                )
                .offset(x: rightX, y: rightY)
                .opacity(isExpanded ? 0 : 1)
                .blur(radius: isExpanded ? 5 : 0)
                .scaleEffect(isExpanded ? 0.75 : 1.0)
                .animation(isExpanded ? .easeOut(duration: 0.12) : .easeOut(duration: 0.22).delay(0.08), value: isExpanded)
                .allowsHitTesting(false)
        }
    }

    private var collapsedCenterTitle: some View {
        let sideClearance = topEarRadius + 8 + 18 + 8
        let summaryText: String = {
            if hasMusic {
                return bridge.currentTrack?.title ?? ""
            }
            return todoStore.incompleteItems.first?.title ?? "待办清单"
        }()

        return Text(summaryText)
            .font(.system(size: 11, weight: .medium, design: settings.fontStyle.design))
            .foregroundStyle(.white.opacity(0.92))
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, sideClearance)
            .frame(width: currentWidth, height: currentHeight, alignment: .leading)
            .opacity(isExpanded ? 0 : 1)
            .blur(radius: isExpanded ? 6 : 0)
            .offset(y: isExpanded ? 5 : 0)
            .animation(isExpanded ? .easeOut(duration: 0.12) : .easeOut(duration: 0.24).delay(0.08), value: isExpanded)
            .allowsHitTesting(false)
    }

    // MARK: - Expanded Dynamic Island Stack (Compact Music + Live Todo List)

    private var expandedDetailsLayer: some View {
        VStack(spacing: 0) {
            if hasMusic {
                compactMusicSection

                // Hairline glass divider (9 + 1 + 9 = 19pt)
                Spacer().frame(height: 9)
                Rectangle()
                    .fill(.white.opacity(0.09))
                    .frame(height: 1)
                Spacer().frame(height: 9)
            }

            IslandTodoSectionView(
                todoStore: todoStore,
                accentColor: accentColor,
                fontDesign: settings.fontStyle.design,
                maxVisibleRows: hasMusic ? 4 : 5,
                showStandaloneControls: !hasMusic,
                onCollapse: collapseImmediately
            )
        }
        .padding(.horizontal, 14 + 16)
        .padding(.top, expandedTopPad)
        .padding(.bottom, 14)
        .frame(width: expandedSize.width, alignment: .top)
        .frame(width: currentWidth, alignment: .top)
        .opacity(isExpanded ? 1 : 0)
        .blur(radius: isExpanded ? 0 : 9)
        .scaleEffect(x: isExpanded ? 1.0 : 0.92, y: isExpanded ? 1.0 : 0.86, anchor: .top)
        .offset(y: isExpanded ? 0 : -12)
        .animation(
            isExpanded
                ? .spring(response: 0.42, dampingFraction: 0.84, blendDuration: 0.12).delay(0.03)
                : .easeOut(duration: 0.15),
            value: isExpanded
        )
        .allowsHitTesting(isExpanded)
    }

    private var compactMusicSection: some View {
        VStack(spacing: 0) {
            // Row 1 (46pt): Hero Artwork Slot + Track Info + Inline Transport + Mode/Collapse
            HStack(spacing: 10) {
                Color.clear
                    .frame(width: 46, height: 46)
                    .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 2) {
                    MarqueeText(
                        text: bridge.currentTrack?.title ?? "",
                        font: .system(size: 13.5, weight: .semibold, design: settings.fontStyle.design),
                        color: .white
                    )

                    Text(bridge.currentTrack?.artist ?? "")
                        .font(.system(size: 11.2, weight: .regular, design: settings.fontStyle.design))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Crisp inline playback transport
                HStack(spacing: 8) {
                    ControlIconButton(systemName: "backward.fill", size: 12.5, tint: .white) {
                        bridge.previousTrack()
                    }
                    ControlIconButton(systemName: isPlaying ? "pause.fill" : "play.fill", size: 16, tint: .white) {
                        bridge.togglePlayPause()
                    }
                    ControlIconButton(systemName: "forward.fill", size: 12.5, tint: .white) {
                        bridge.nextTrack()
                    }
                }

                // Right column: Waveform slot on top + Quick mode/collapse icons below
                VStack(alignment: .trailing, spacing: 5) {
                    Color.clear
                        .frame(width: 22, height: 16)
                        .allowsHitTesting(false)

                    HStack(spacing: 3) {
                        IslandIconButton(systemName: "opticaldisc", size: 10.5, helpText: "切换至黑胶唱片摆件") {
                            onSelectMode(.vinyl)
                        }
                        IslandIconButton(systemName: "rectangle.inset.filled", size: 10.5, helpText: "切换至极简桌面小挂件") {
                            onSelectMode(.minimalCard)
                        }
                        IslandIconButton(systemName: "chevron.up", size: 10, helpText: "立即收起灵动岛") {
                            collapseImmediately()
                        }
                    }
                }
            }
            .frame(height: 46)

            Spacer().frame(height: 8)

            // Row 2 (14pt): Scrubbable timeline + timestamps + quick lyrics toggle
            HStack(spacing: 7) {
                Text(formatTime(bridge.currentPosition))
                    .font(.system(size: 9.8, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.52))
                    .frame(width: 30, alignment: .leading)

                islandProgressBar

                Text(formatTime(bridge.currentTrack?.duration ?? 0))
                    .font(.system(size: 9.8, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.52))
                    .frame(width: 30, alignment: .trailing)

                IslandIconButton(
                    systemName: settings.showLyrics ? "quote.bubble.fill" : "quote.bubble",
                    size: 10.5,
                    tint: settings.showLyrics ? accentColor : .white.opacity(0.45),
                    helpText: settings.showLyrics ? "隐藏歌词" : "显示歌词"
                ) {
                    settings.showLyrics.toggle()
                    bridge.refreshLyricsForCurrentTrack()
                }
            }
            .frame(height: 14)

            // Optional Row 3: Embedded synced lyric line
            if hasActiveLyric, let line = bridge.currentLyricLine {
                Spacer().frame(height: 6)
                VStack(spacing: 1.5) {
                    Text(line.text)
                        .font(.system(size: 11.5, weight: .medium, design: settings.fontStyle.design))
                        .foregroundStyle(.white.opacity(0.90))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .id("island-orig-\(line.id)")
                        .transition(.opacity.combined(with: .offset(y: 3)))

                    if hasTranslation, let trans = line.translation {
                        Text(trans)
                            .font(.system(size: 10.2, weight: .regular, design: settings.fontStyle.design))
                            .foregroundStyle(.white.opacity(0.58))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .id("island-trans-\(line.id)")
                            .transition(.opacity.combined(with: .offset(y: 2)))
                    }
                }
                .frame(height: hasTranslation ? 30 : 16)
                .animation(.spring(response: 0.38, dampingFraction: 0.86), value: line.id)
            }
        }
    }

    private var islandProgressBar: some View {
        let barHeight: CGFloat = isDraggingBar ? 5.8 : 3.4

        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(.white.opacity(isDraggingBar ? 0.24 : 0.17))
                    .frame(height: barHeight)

                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.white.opacity(0.95), accentColor.opacity(0.95)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(
                        width: max(barHeight, geo.size.width * CGFloat(bridge.progress)),
                        height: barHeight
                    )
                    .shadow(color: accentColor.opacity(isDraggingBar ? 0.55 : 0.0), radius: 5, x: 0, y: 0)
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !isDraggingBar {
                            isDraggingBar = true
                            bridge.beginScrubbing()
                        }
                        let ratio = geo.size.width > 0 ? Double(value.location.x / geo.size.width) : 0
                        bridge.updateScrubbing(progress: ratio)
                    }
                    .onEnded { value in
                        let ratio = geo.size.width > 0 ? Double(value.location.x / geo.size.width) : 0
                        isDraggingBar = false
                        bridge.commitScrubbing(progress: ratio)
                        if !hoverStore.isHovering {
                            handleHoverChange(false)
                        }
                    }
            )
        }
        .frame(height: 12)
        .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isDraggingBar)
    }

    // MARK: - Debounced Hover Expand / Collapse

    private func expandImmediately() {
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        hoverStore.suppressExpandUntilExit = false
        guard !isExpanded else { return }
        onExpansionChange(true)
        withAnimation(Self.expandSpring) {
            isAnticipating = false
            isExpanded = true
        }
    }

    private func collapseImmediately() {
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        isDraggingBar = false
        todoStore.isEditingInput = false
        todoStore.isSummoned = false
        hoverStore.suppressExpandUntilExit = true
        onExpansionChange(false)
        withAnimation(Self.collapseSpring) {
            isAnticipating = false
            isExpanded = false
        }
    }

    private func handleHoverChange(_ hovering: Bool) {
        collapseWorkItem?.cancel()
        collapseWorkItem = nil

        if hovering {
            guard !isExpanded, !hoverStore.suppressExpandUntilExit else { return }
            withAnimation(Self.anticipationSpring) {
                isAnticipating = true
            }
            let item = DispatchWorkItem {
                Task { @MainActor in
                    guard hoverStore.isHovering, !hoverStore.suppressExpandUntilExit, !isExpanded else { return }
                    onExpansionChange(true)
                    withAnimation(Self.expandSpring) {
                        isAnticipating = false
                        isExpanded = true
                    }
                }
            }
            collapseWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: item)
        } else {
            if !isExpanded {
                if isAnticipating {
                    withAnimation(Self.anticipationSpring) {
                        isAnticipating = false
                    }
                }
                return
            }

            // Never collapse on accidental mouse drift while the user has unsaved text or summoned input.
            if todoStore.hasUnsavedDraft || todoStore.isSummoned {
                return
            }

            let item = DispatchWorkItem {
                Task { @MainActor in
                    guard !isDraggingBar, !hoverStore.isHovering, !todoStore.hasUnsavedDraft, !todoStore.isSummoned else {
                        return
                    }
                    todoStore.isEditingInput = false
                    onExpansionChange(false)
                    withAnimation(Self.collapseSpring) {
                        isAnticipating = false
                        isExpanded = false
                    }
                }
            }
            collapseWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: item)
        }
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Tactile Apple-style press compression + soft circular hover halo.
struct TactileCircleButtonStyle: ButtonStyle {
    var hovered: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Circle()
                    .fill(.white.opacity(configuration.isPressed ? 0.22 : (hovered ? 0.13 : 0.0)))
            )
            .scaleEffect(configuration.isPressed ? 0.86 : (hovered ? 1.06 : 1.0))
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
            .animation(.spring(response: 0.24, dampingFraction: 0.78), value: hovered)
    }
}

private struct IslandIconButton: View {
    let systemName: String
    var size: CGFloat = 11
    var tint: Color = .white.opacity(0.68)
    let helpText: String
    let action: () -> Void

    @State private var hovered: Bool = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(hovered ? .white : tint)
                .frame(width: 22, height: 22)
                .contentShape(Circle())
        }
        .buttonStyle(TactileCircleButtonStyle(hovered: hovered))
        .help(helpText)
        .onHover { hovered = $0 }
    }
}
