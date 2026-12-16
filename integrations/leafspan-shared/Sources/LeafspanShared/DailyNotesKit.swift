import Foundation

public struct LeafspanDailyNoteEntry: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let url: URL
    public let dateKey: String
    public let date: Date
    public let preview: String
    public let openTaskCount: Int
    public let completedTaskCount: Int

    public init(
        url: URL,
        dateKey: String,
        date: Date,
        preview: String,
        openTaskCount: Int,
        completedTaskCount: Int
    ) {
        self.id = url.standardizedFileURL.path
        self.url = url.standardizedFileURL
        self.dateKey = dateKey
        self.date = date
        self.preview = preview
        self.openTaskCount = openTaskCount
        self.completedTaskCount = completedTaskCount
    }
}

public struct LeafspanWorkspaceTask: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let fileURL: URL
    public let noteTitle: String
    public let lineNumber: Int
    public let text: String
    public let isCompleted: Bool
    public let isFromDailyNote: Bool

    public init(
        fileURL: URL,
        noteTitle: String,
        lineNumber: Int,
        text: String,
        isCompleted: Bool,
        isFromDailyNote: Bool
    ) {
        let normalized = fileURL.standardizedFileURL
        self.id = "\(normalized.path):\(lineNumber)"
        self.fileURL = normalized
        self.noteTitle = noteTitle
        self.lineNumber = lineNumber
        self.text = text
        self.isCompleted = isCompleted
        self.isFromDailyNote = isFromDailyNote
    }
}

public enum LeafspanDailyNotesStore {
    public static let folderName = "Daily Notes"

    public static func dailyNotesDirectory(in workspaceRoot: URL) -> URL {
        workspaceRoot.standardizedFileURL.appendingPathComponent(folderName, isDirectory: true)
    }

    public static func dateKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 2000
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    public static func parseDateKey(_ key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3,
              parts[0].count == 4,
              parts[1].count == 2,
              parts[2].count == 2,
              let y = Int(parts[0]),
              let m = Int(parts[1]),
              let d = Int(parts[2]) else { return nil }
        var comps = DateComponents()
        comps.calendar = calendar
        comps.year = y
        comps.month = m
        comps.day = d
        return calendar.date(from: comps)
    }

    /// Open an existing Daily Note for `date`, or create one inside `Daily Notes/YYYY-MM-DD.md`.
    /// When creating a new note and `carryOverUnfinishedTasks` is true, any unchecked tasks
    /// from the most recent prior Daily Note are carried into today's priority section.
    @discardableResult
    public static func openOrCreateDailyNote(
        for date: Date = Date(),
        in workspaceRoot: URL,
        preferChinese: Bool = false,
        carryOverUnfinishedTasks: Bool = true,
        calendar: Calendar = .current
    ) throws -> (url: URL, created: Bool) {
        let dir = dailyNotesDirectory(in: workspaceRoot)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let key = dateKey(for: date, calendar: calendar)
        let targetURL = dir.appendingPathComponent("\(key).md")
        if FileManager.default.fileExists(atPath: targetURL.path) {
            return (targetURL.standardizedFileURL, false)
        }

        let carriedTasks: [String] = carryOverUnfinishedTasks
            ? unfinishedTasksFromLatestPriorDailyNote(beforeDateKey: key, in: workspaceRoot, calendar: calendar)
            : []

        let markdown = renderDailyNoteMarkdown(
            date: date,
            dateKey: key,
            preferChinese: preferChinese,
            carriedTasks: carriedTasks,
            calendar: calendar
        )
        try markdown.write(to: targetURL, atomically: true, encoding: .utf8)
        return (targetURL.standardizedFileURL, true)
    }

    public static func renderDailyNoteMarkdown(
        date: Date,
        dateKey: String,
        preferChinese: Bool,
        carriedTasks: [String] = [],
        calendar: Calendar = .current
    ) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: preferChinese ? "zh_Hans_CN" : "en_US_POSIX")
        formatter.dateFormat = "EEEE"
        let weekday = formatter.string(from: date)

        let priorityBlock: String
        if carriedTasks.isEmpty {
            priorityBlock = "- [ ] "
        } else {
            priorityBlock = carriedTasks.map { "- [ ] \($0)" }.joined(separator: "\n") + "\n- [ ] "
        }

        if preferChinese {
            return """
            ---
            title: "\(dateKey)"
            date: \(dateKey)
            tags: [daily]
            status: active
            ---

            # \(dateKey) \(weekday)

            ## 今日重点
            \(priorityBlock)

            ## 随记与想法
            - 

            ## 复盘
            - 
            """
        } else {
            return """
            ---
            title: "\(dateKey)"
            date: \(dateKey)
            tags: [daily]
            status: active
            ---

            # \(dateKey) (\(weekday))

            ## Top Priorities
            \(priorityBlock)

            ## Notes & Capture
            - 

            ## Reflection
            - 
            """
        }
    }

    public static func scanDailyNotes(
        in workspaceRoot: URL,
        calendar: Calendar = .current
    ) -> [LeafspanDailyNoteEntry] {
        let dir = dailyNotesDirectory(in: workspaceRoot)
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey, .ubiquitousItemDownloadingStatusKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var entries: [LeafspanDailyNoteEntry] = []
        for url in urls where url.pathExtension.lowercased() == "md" {
            let values = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
            if values?.ubiquitousItemDownloadingStatus == .notDownloaded {
                continue
            }
            let stem = url.deletingPathExtension().lastPathComponent
            guard let parsedDate = parseDateKey(stem, calendar: calendar),
                  let text = try? String(contentsOf: url, encoding: .utf8) else {
                continue
            }
            let stats = summarizeDailyMarkdown(text)
            entries.append(
                LeafspanDailyNoteEntry(
                    url: url,
                    dateKey: stem,
                    date: parsedDate,
                    preview: stats.preview,
                    openTaskCount: stats.openTasks,
                    completedTaskCount: stats.completedTasks
                )
            )
        }
        return entries.sorted { $0.dateKey > $1.dateKey }
    }

    public static func scanWorkspaceTasks(
        in workspaceRoot: URL,
        includeCompleted: Bool = false,
        limit: Int = 200
    ) -> [LeafspanWorkspaceTask] {
        let root = workspaceRoot.standardizedFileURL
        let dailyPrefix = dailyNotesDirectory(in: root).path + "/"
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }

        var mdFiles: [(url: URL, modified: Date, isDaily: Bool)] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey])
            if values?.isDirectory == true {
                if name.hasPrefix(".") || name == "Templates" || name == ".pks-assets" {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard url.pathExtension.lowercased() == "md",
                  values?.ubiquitousItemDownloadingStatus != .notDownloaded else { continue }
            let std = url.standardizedFileURL
            let isDaily = std.path.hasPrefix(dailyPrefix)
            let modified = values?.contentModificationDate ?? .distantPast
            mdFiles.append((std, modified, isDaily))
        }

        // Prioritize daily notes first (newest date first), then recently modified notes.
        mdFiles.sort { lhs, rhs in
            if lhs.isDaily != rhs.isDaily { return lhs.isDaily }
            if lhs.isDaily && rhs.isDaily {
                return lhs.url.lastPathComponent > rhs.url.lastPathComponent
            }
            return lhs.modified > rhs.modified
        }

        var tasks: [LeafspanWorkspaceTask] = []
        for file in mdFiles {
            guard let text = try? String(contentsOf: file.url, encoding: .utf8) else { continue }
            let noteTitle = file.url.deletingPathExtension().lastPathComponent
            let extracted = extractTasks(
                from: text,
                fileURL: file.url,
                noteTitle: noteTitle,
                isFromDailyNote: file.isDaily,
                includeCompleted: includeCompleted
            )
            tasks.append(contentsOf: extracted)
            if tasks.count >= limit {
                return Array(tasks.prefix(limit))
            }
        }
        return tasks
    }

    @discardableResult
    public static func toggleTask(_ task: LeafspanWorkspaceTask) throws -> Bool {
        let content = try String(contentsOf: task.fileURL, encoding: .utf8)
        let usesCRLF = content.contains("\r\n")
        let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = normalized.components(separatedBy: "\n")
        guard task.lineNumber >= 0, task.lineNumber < lines.count else { return false }

        guard let toggled = togglingTaskLine(lines[task.lineNumber]) else { return false }
        lines[task.lineNumber] = toggled.line
        let rebuilt = lines.joined(separator: usesCRLF ? "\r\n" : "\n")
        try rebuilt.write(to: task.fileURL, atomically: true, encoding: .utf8)
        return toggled.isCompleted
    }

    public static func streakDays(
        from entries: [LeafspanDailyNoteEntry],
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        let keys = Set(entries.map(\.dateKey))
        guard !keys.isEmpty else { return 0 }
        var cursor = calendar.startOfDay(for: referenceDate)
        if !keys.contains(dateKey(for: cursor, calendar: calendar)) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor),
                  keys.contains(dateKey(for: yesterday, calendar: calendar)) else {
                return 0
            }
            cursor = yesterday
        }
        var count = 0
        while keys.contains(dateKey(for: cursor, calendar: calendar)) {
            count += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }
        return count
    }

    // MARK: - Private Helpers

    private static func unfinishedTasksFromLatestPriorDailyNote(
        beforeDateKey key: String,
        in workspaceRoot: URL,
        calendar: Calendar
    ) -> [String] {
        let entries = scanDailyNotes(in: workspaceRoot, calendar: calendar)
        guard let latestPrior = entries.first(where: { $0.dateKey < key }),
              let content = try? String(contentsOf: latestPrior.url, encoding: .utf8) else {
            return []
        }
        return extractTasks(
            from: content,
            fileURL: latestPrior.url,
            noteTitle: latestPrior.dateKey,
            isFromDailyNote: true,
            includeCompleted: false
        )
        .map(\.text)
        .filter { !$0.isEmpty }
    }

    private static func summarizeDailyMarkdown(_ text: String) -> (preview: String, openTasks: Int, completedTasks: Int) {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var inFrontmatter = false
        var preview = ""
        var openTasks = 0
        var completedTasks = 0

        for (index, rawLine) in lines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if index == 0 && trimmed == "---" {
                inFrontmatter = true
                continue
            }
            if inFrontmatter {
                if trimmed == "---" { inFrontmatter = false }
                continue
            }
            if let parsed = parseTaskLine(rawLine) {
                if parsed.isCompleted {
                    completedTasks += 1
                } else {
                    openTasks += 1
                }
                if preview.isEmpty && !parsed.text.isEmpty {
                    preview = parsed.text
                }
                continue
            }
            if preview.isEmpty,
               !trimmed.isEmpty,
               !trimmed.hasPrefix("#"),
               trimmed != "-" && trimmed != "*" && trimmed != "+" {
                preview = trimmed.hasPrefix("- ") ? String(trimmed.dropFirst(2)) : trimmed
            }
        }
        return (preview, openTasks, completedTasks)
    }

    private static func extractTasks(
        from text: String,
        fileURL: URL,
        noteTitle: String,
        isFromDailyNote: Bool,
        includeCompleted: Bool
    ) -> [LeafspanWorkspaceTask] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var inFence = false
        var result: [LeafspanWorkspaceTask] = []

        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                continue
            }
            if inFence { continue }
            guard let parsed = parseTaskLine(line), !parsed.text.isEmpty else { continue }
            if !includeCompleted && parsed.isCompleted { continue }
            result.append(
                LeafspanWorkspaceTask(
                    fileURL: fileURL,
                    noteTitle: noteTitle,
                    lineNumber: idx,
                    text: parsed.text,
                    isCompleted: parsed.isCompleted,
                    isFromDailyNote: isFromDailyNote
                )
            )
        }
        return result
    }

    private static func parseTaskLine(_ line: String) -> (text: String, isCompleted: Bool)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let marker = trimmed.first, marker == "-" || marker == "*" || marker == "+" else {
            return nil
        }
        let afterMarker = trimmed.dropFirst()
        if afterMarker.hasPrefix(" [ ] ") {
            return (String(afterMarker.dropFirst(5)).trimmingCharacters(in: .whitespaces), false)
        }
        if afterMarker.hasPrefix(" [x] ") || afterMarker.hasPrefix(" [X] ") {
            return (String(afterMarker.dropFirst(5)).trimmingCharacters(in: .whitespaces), true)
        }
        return nil
    }

    private static func togglingTaskLine(_ line: String) -> (line: String, isCompleted: Bool)? {
        var indent = ""
        for ch in line {
            if ch == " " || ch == "\t" { indent.append(ch) } else { break }
        }
        let rest = String(line.dropFirst(indent.count))
        guard let marker = rest.first, marker == "-" || marker == "*" || marker == "+" else {
            return nil
        }
        let afterMarker = rest.dropFirst()
        if afterMarker.hasPrefix(" [ ] ") {
            return ("\(indent)\(marker) [x] " + afterMarker.dropFirst(5), true)
        }
        if afterMarker.hasPrefix(" [x] ") || afterMarker.hasPrefix(" [X] ") {
            return ("\(indent)\(marker) [ ] " + afterMarker.dropFirst(5), false)
        }
        return nil
    }
}
