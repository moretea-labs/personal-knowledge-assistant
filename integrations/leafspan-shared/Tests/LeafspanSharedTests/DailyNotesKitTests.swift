import Foundation
import Testing
@testable import LeafspanShared

@Suite("Daily Notes & Cross-Document Task Rollup")
struct DailyNotesKitTests {
    private func makeTempWorkspace() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanDailyNotesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("Creates daily note, carries over unfinished tasks, and avoids duplicates")
    func createsDailyNoteAndCarriesOverTasks() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let day1 = cal.date(from: DateComponents(year: 2026, month: 12, day: 14))!
        let day2 = cal.date(from: DateComponents(year: 2026, month: 12, day: 15))!

        let first = try LeafspanDailyNotesStore.openOrCreateDailyNote(
            for: day1,
            in: root,
            preferChinese: true,
            calendar: cal
        )
        #expect(first.created == true)
        #expect(first.url.lastPathComponent == "2026-12-14.md")

        let day1Content = """
        ---
        title: "2026-12-14"
        date: 2026-12-14
        tags: [daily]
        ---

        # 2026-12-14

        ## 今日重点
        - [x] 已完成任务
        - [ ] 未完成的跟进事项
        """
        try day1Content.write(to: first.url, atomically: true, encoding: .utf8)

        // Opening day1 again must not recreate or overwrite.
        let reopen = try LeafspanDailyNotesStore.openOrCreateDailyNote(
            for: day1,
            in: root,
            preferChinese: true,
            calendar: cal
        )
        #expect(reopen.created == false)

        // Creating day2 carries over the unfinished task from day1.
        let second = try LeafspanDailyNotesStore.openOrCreateDailyNote(
            for: day2,
            in: root,
            preferChinese: true,
            calendar: cal
        )
        #expect(second.created == true)
        let day2Text = try String(contentsOf: second.url, encoding: .utf8)
        #expect(day2Text.contains("- [ ] 未完成的跟进事项"))
        #expect(!day2Text.contains("已完成任务"))

        let entries = LeafspanDailyNotesStore.scanDailyNotes(in: root, calendar: cal)
        #expect(entries.count == 2)
        #expect(entries.first?.dateKey == "2026-12-15")
        #expect(LeafspanDailyNotesStore.streakDays(from: entries, referenceDate: day2, calendar: cal) == 2)
    }

    @Test("Scans workspace tasks across files and toggles completion on disk")
    func scansAndTogglesWorkspaceTasks() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let projectNote = root.appendingPathComponent("Project Plan.md")
        try """
        # Project Plan
        - [ ] Ship Daily Notes
        - [x] Fix Paste
        ```markdown
        - [ ] Ignored inside code fence
        ```
        """.write(to: projectNote, atomically: true, encoding: .utf8)

        let openTasks = LeafspanDailyNotesStore.scanWorkspaceTasks(in: root, includeCompleted: false)
        #expect(openTasks.count == 1)
        #expect(openTasks.first?.text == "Ship Daily Notes")

        let toggledToDone = try LeafspanDailyNotesStore.toggleTask(openTasks[0])
        #expect(toggledToDone == true)

        let remainingOpen = LeafspanDailyNotesStore.scanWorkspaceTasks(in: root, includeCompleted: false)
        #expect(remainingOpen.isEmpty)

        let allTasks = LeafspanDailyNotesStore.scanWorkspaceTasks(in: root, includeCompleted: true)
        #expect(allTasks.count == 2)
    }
}
