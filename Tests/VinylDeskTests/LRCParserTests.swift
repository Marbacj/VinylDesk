import Foundation
import Testing
@testable import VinylDesk

@Suite("LRCParser Tests")
struct LRCParserTests {
    @Test("Parses standard LRC with multiple timestamps and millisecond precision")
    func parseStandardAndMultiTimestamp() {
        let lrc = """
        [ti:Sample Track]
        [ar:Artist]
        [00:01.20]First line
        [00:05.500][00:15.00]Repeated chorus
        [00:10.00]Second verse
        """

        let lines = LRCParser.parse(lrc: lrc)
        #expect(lines.count == 4)
        #expect(lines[0].text == "First line")
        #expect(abs(lines[0].time - 1.2) < 0.001)
        #expect(lines[1].text == "Repeated chorus")
        #expect(abs(lines[1].time - 5.5) < 0.001)
        #expect(lines[2].text == "Second verse")
        #expect(lines[3].text == "Repeated chorus")
        #expect(abs(lines[3].time - 15.0) < 0.001)
    }

    @Test("Merges bilingual translation LRC accurately")
    func mergeBilingualTranslations() {
        let orig = """
        [00:12.00]Hello from the other side
        [00:16.50]I must've called a thousand times
        """
        let trans = """
        [00:12.10]来自彼岸的问候
        [00:16.45]我一定打过上千次电话
        """

        let lines = LRCParser.parse(lrc: orig, translationLRC: trans)
        #expect(lines.count == 2)
        #expect(lines[0].translation == "来自彼岸的问候")
        #expect(lines[1].translation == "我一定打过上千次电话")
    }

    @Test("Finds active line using binary search with subtle visual lead-in")
    func activeLineLookup() {
        let lines = [
            LyricLine(time: 5.0, text: "Line 1"),
            LyricLine(time: 10.0, text: "Line 2"),
            LyricLine(time: 15.0, text: "Line 3")
        ]

        #expect(LRCParser.activeLine(in: lines, at: 1.0) == nil)
        #expect(LRCParser.activeLine(in: lines, at: 5.0)?.text == "Line 1")
        #expect(LRCParser.activeLine(in: lines, at: 9.9)?.text == "Line 2")
        #expect(LRCParser.activeLine(in: lines, at: 20.0)?.text == "Line 3")
    }

    @Test("Applies offset tag properly")
    func offsetSupport() {
        let lrc = """
        [offset:500]
        [00:10.00]Shifted line
        """
        let lines = LRCParser.parse(lrc: lrc)
        #expect(lines.count == 1)
        #expect(abs(lines[0].time - 9.5) < 0.001)
    }

    @Test("Normalizes Chinese and English instrumental markers to 'Pure music, please enjoy'")
    func instrumentalNormalization() {
        let neteaseStyle = """
        [00:00.00] 作曲 : Joe Hisaishi
        [99:00.00]纯音乐，请欣赏
        """
        let parsed1 = LRCParser.parse(lrc: neteaseStyle)
        #expect(parsed1 == [LyricLine(time: 0, text: "Pure music, please enjoy")])
        #expect(LRCParser.activeLine(in: parsed1, at: 0)?.text == "Pure music, please enjoy")
        #expect(LRCParser.activeLine(in: parsed1, at: 180)?.text == "Pure music, please enjoy")

        let noLyricNotice = "[00:00.00]此歌曲为没有填词的纯音乐，请欣赏"
        #expect(LRCParser.parse(lrc: noLyricNotice) == [.instrumentalPlaceholder])

        let untimed = "纯音乐，请欣赏"
        #expect(LRCParser.parse(lrc: untimed) == [.instrumentalPlaceholder])
    }
}

@Suite("DynamicIslandLayout & TodoStore Tests")
struct DynamicIslandAndTodoTests {
    @Test("Collapsed island stays flush with menu bar / notch without overhanging window title bars")
    func collapsedFitsMenuBar() {
        let externalMetrics = ScreenNotchMetrics(
            screenFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            hasHardwareNotch: false,
            notchWidth: 164,
            notchHeight: 30
        )
        let externalBody = DynamicIslandLayout.bodyRect(
            metrics: externalMetrics,
            expanded: false,
            state: IslandContentState(hasMusic: true, hasLyric: true, hasTranslation: true, todoRowCount: 2, incompleteTodoCount: 2)
        )
        #expect(externalBody.maxY == 1080)
        #expect(externalBody.minY == 1050)
        #expect(externalBody.height == 30)

        let notchMetrics = ScreenNotchMetrics(
            screenFrame: CGRect(x: -1512, y: 0, width: 1512, height: 982),
            hasHardwareNotch: true,
            notchWidth: 185,
            notchHeight: 32
        )
        let notchBodyNoTodo = DynamicIslandLayout.bodyRect(
            metrics: notchMetrics,
            expanded: false,
            state: IslandContentState(hasMusic: true, hasLyric: false, hasTranslation: false, todoRowCount: 0, incompleteTodoCount: 0)
        )
        let notchBodyWithTodos = DynamicIslandLayout.bodyRect(
            metrics: notchMetrics,
            expanded: false,
            state: IslandContentState(hasMusic: true, hasLyric: false, hasTranslation: false, todoRowCount: 15, incompleteTodoCount: 15)
        )
        #expect(notchBodyNoTodo.maxY == 982)
        #expect(notchBodyNoTodo.minY == 950)
        #expect(notchBodyNoTodo.width == 259)
        // Strictly invariant width so adding Todos never encroaches on macOS menu-bar expand chevron
        #expect(notchBodyWithTodos.width == notchBodyNoTodo.width)
    }

    @Test("Expanded island scales cleanly between Music+Todo mode and Todo-only mode")
    func expandedScalesForMusicAndTodo() {
        let notchMetrics = ScreenNotchMetrics(
            screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            hasHardwareNotch: true,
            notchWidth: 185,
            notchHeight: 32
        )
        let topPad = DynamicIslandLayout.expandedTopPadding(metrics: notchMetrics)
        #expect(topPad > notchMetrics.notchHeight)

        let todoOnlySize = DynamicIslandLayout.expandedSize(
            metrics: notchMetrics,
            state: IslandContentState(hasMusic: false, todoRowCount: 2, incompleteTodoCount: 2)
        )
        let combinedSize = DynamicIslandLayout.expandedSize(
            metrics: notchMetrics,
            state: IslandContentState(hasMusic: true, todoRowCount: 2, incompleteTodoCount: 2)
        )
        #expect(combinedSize.height > todoOnlySize.height)
    }

    @Test("TodoStore persists, orders incomplete first, toggles, and clears completed")
    @MainActor
    func todoStoreOperations() {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("vinyldesk-todo-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = TodoStore(storageURL: tempURL)
        #expect(store.items.isEmpty)

        store.add("First task")
        store.add("Second task")
        #expect(store.incompleteCount == 2)
        #expect(store.displayItems.map(\.title) == ["Second task", "First task"])

        let secondID = store.displayItems[0].id
        store.toggle(secondID)
        #expect(store.incompleteCount == 1)
        #expect(store.completedCount == 1)
        // Incomplete item automatically floats above completed item
        #expect(store.displayItems.map(\.title) == ["First task", "Second task"])

        // Reload from disk to verify persistence
        let reloaded = TodoStore(storageURL: tempURL)
        #expect(reloaded.incompleteCount == 1)
        #expect(reloaded.completedCount == 1)

        reloaded.clearCompleted()
        #expect(reloaded.items.count == 1)
        #expect(reloaded.items[0].title == "First task")
    }
}
