import AppKit
import SwiftUI

/// AppKit `NSTextField` wrapper designed specifically for non-activating `LSUIElement` panels:
/// - Activates & promotes the panel to key window on click so macOS Chinese IMEs (e.g. WeChat IME / Pinyin)
///   position candidate windows and compose marked text reliably.
/// - Implements `Cmd+C / V / X / A / Z` without needing a main menu bar `Edit` menu.
/// - Handles `Return` (submit) and `Escape` (dismiss focus).
struct IslandTodoTextField: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    var summonToken: Int
    var placeholder: String
    var onSubmit: () -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> KeyFriendlyNSTextField {
        let tf = KeyFriendlyNSTextField()
        tf.delegate = context.coordinator
        tf.isBordered = false
        tf.drawsBackground = false
        tf.focusRingType = .none
        tf.font = .systemFont(ofSize: 12, weight: .regular)
        tf.textColor = NSColor.white.withAlphaComponent(0.94)
        tf.maximumNumberOfLines = 1
        tf.cell?.usesSingleLineMode = true
        tf.cell?.wraps = false
        tf.cell?.isScrollable = true
        tf.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: NSColor.white.withAlphaComponent(0.38),
                .font: NSFont.systemFont(ofSize: 11.8, weight: .regular)
            ]
        )
        tf.onFocusRequest = { [weak tf] in
            guard let tf, let window = tf.window else { return }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(tf)
            context.coordinator.parent.isFocused = true
        }
        return tf
    }

    func updateNSView(_ nsView: KeyFriendlyNSTextField, context: Context) {
        context.coordinator.parent = self

        let hasMarked = (nsView.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
        if !hasMarked && nsView.stringValue != text {
            nsView.stringValue = text
        }

        if context.coordinator.lastSummonToken != summonToken {
            context.coordinator.lastSummonToken = summonToken
            if summonToken > 0 {
                let coordinator = context.coordinator
                Task { @MainActor [weak nsView] in
                    guard let nsView, let window = nsView.window else { return }
                    NSApp.activate(ignoringOtherApps: true)
                    window.makeKeyAndOrderFront(nil)
                    window.makeFirstResponder(nsView)
                    coordinator.parent.isFocused = true
                }
            }
        } else if !isFocused, let window = nsView.window,
                  let responder = window.firstResponder as? NSView,
                  responder === nsView || responder.isDescendant(of: nsView) {
            if !hasMarked {
                window.makeFirstResponder(nil)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: IslandTodoTextField
        var lastSummonToken: Int

        init(parent: IslandTodoTextField) {
            self.parent = parent
            self.lastSummonToken = parent.summonToken
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            parent.isFocused = true
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let tf = obj.object as? NSTextField else { return }
            parent.text = tf.stringValue
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            parent.isFocused = false
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            // Do not intercept Return/Escape while Chinese IME has active uncommitted Pinyin marked text.
            if textView.hasMarkedText() {
                return false
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                control.window?.makeFirstResponder(nil)
                parent.isFocused = false
                parent.onCancel()
                return true
            }
            return false
        }
    }
}

final class KeyFriendlyNSTextField: NSTextField {
    var onFocusRequest: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onFocusRequest?()
        super.mouseDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .command, let chars = event.charactersIgnoringModifiers?.lowercased() {
                switch chars {
                case "v":
                    if NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self) { return true }
                case "c":
                    if NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self) { return true }
                case "x":
                    if NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self) { return true }
                case "a":
                    if NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self) { return true }
                case "z":
                    if let editor = currentEditor(), editor.undoManager?.canUndo == true {
                        editor.undoManager?.undo()
                        return true
                    }
                default:
                    break
                }
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

struct IslandTodoSectionView: View {
    @Bindable var todoStore: TodoStore
    let accentColor: Color
    let fontDesign: Font.Design
    let maxVisibleRows: Int
    let showStandaloneControls: Bool
    let onCollapse: () -> Void

    private var items: [TodoItem] { todoStore.displayItems }

    private var listAreaHeight: CGFloat {
        DynamicIslandLayout.todoListAreaHeight(
            totalCount: items.count,
            maxVisibleRows: maxVisibleRows
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            // 1. Header row (20pt)
            HStack(spacing: 6) {
                if showStandaloneControls {
                    // Reserved slot where the morphing checklist icon lands in pure-Todo mode
                    Color.clear
                        .frame(width: 20, height: 20)
                        .allowsHitTesting(false)
                } else {
                    Image(systemName: "checklist")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accentColor)
                }

                Text("待办清单")
                    .font(.system(size: 11.5, weight: .semibold, design: fontDesign))
                    .foregroundStyle(.white.opacity(0.88))

                if todoStore.incompleteCount > 0 {
                    Text("\(todoStore.incompleteCount)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1)
                        .background(accentColor.opacity(0.82), in: Capsule(style: .continuous))
                }

                Spacer(minLength: 4)

                if todoStore.completedCount > 0 {
                    Button {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                            todoStore.clearCompleted()
                        }
                    } label: {
                        Text("清理已完成")
                            .font(.system(size: 10.2, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.white.opacity(0.08), in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }

                if showStandaloneControls {
                    Button(action: onCollapse) {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.68))
                            .frame(width: 22, height: 22)
                            .background(.white.opacity(0.08), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("收起灵动岛")
                }
            }
            .frame(height: 20)

            Spacer().frame(height: 6)

            // 2. Todo rows or subtle empty prompt
            if items.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.35))
                    Text("今日暂无待办，下方输入回车即可添加")
                        .font(.system(size: 11.2, weight: .regular, design: fontDesign))
                        .foregroundStyle(.white.opacity(0.40))
                    Spacer()
                }
                .frame(height: listAreaHeight)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 3) {
                        ForEach(items) { item in
                            TodoRowView(
                                item: item,
                                accentColor: accentColor,
                                fontDesign: fontDesign,
                                onToggle: {
                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.80)) {
                                        todoStore.toggle(item.id)
                                    }
                                },
                                onDelete: {
                                    withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                                        todoStore.delete(item.id)
                                    }
                                }
                            )
                        }
                    }
                }
                .frame(height: listAreaHeight)
            }

            Spacer().frame(height: 7)

            // 3. Quick-add input pill (30pt)
            HStack(spacing: 7) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(todoStore.isEditingInput ? accentColor : .white.opacity(0.42))

                IslandTodoTextField(
                    text: $todoStore.draftText,
                    isFocused: $todoStore.isEditingInput,
                    summonToken: todoStore.summonToken,
                    placeholder: "添加待办事项，回车保存…",
                    onSubmit: {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                            todoStore.submitDraft()
                        }
                    },
                    onCancel: {
                        todoStore.isSummoned = false
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if todoStore.hasUnsavedDraft {
                    Button {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                            todoStore.submitDraft()
                        }
                    } label: {
                        Image(systemName: "return")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(accentColor.opacity(0.88), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                Capsule(style: .continuous)
                    .fill(.white.opacity(todoStore.isEditingInput ? 0.12 : 0.07))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        todoStore.isEditingInput ? accentColor.opacity(0.62) : .white.opacity(0.09),
                        lineWidth: 0.75
                    )
            )
            .animation(.easeOut(duration: 0.16), value: todoStore.isEditingInput)
            .animation(.spring(response: 0.24, dampingFraction: 0.80), value: todoStore.hasUnsavedDraft)
        }
    }
}

private struct TodoRowView: View {
    let item: TodoItem
    let accentColor: Color
    let fontDesign: Font.Design
    let onToggle: () -> Void
    let onDelete: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onToggle) {
                ZStack {
                    Circle()
                        .strokeBorder(
                            item.isCompleted ? accentColor : .white.opacity(isHovered ? 0.68 : 0.38),
                            lineWidth: 1.35
                        )
                        .frame(width: 15, height: 15)

                    if item.isCompleted {
                        Circle()
                            .fill(accentColor)
                            .frame(width: 15, height: 15)
                            .transition(.scale)

                        Image(systemName: "checkmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white)
                            .transition(.scale)
                    }
                }
                .frame(width: 18, height: 18)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)

            Text(item.title)
                .font(.system(size: 12, weight: item.isCompleted ? .regular : .medium, design: fontDesign))
                .foregroundStyle(.white.opacity(item.isCompleted ? 0.40 : 0.92))
                .strikethrough(item.isCompleted, color: .white.opacity(0.38))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: onToggle)

            if isHovered {
                Button(action: onDelete) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(width: 18, height: 18)
                        .background(.white.opacity(0.10), in: Circle())
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 26)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(.white.opacity(isHovered ? 0.06 : 0.0))
        )
        .onHover { isHovered = $0 }
    }
}
