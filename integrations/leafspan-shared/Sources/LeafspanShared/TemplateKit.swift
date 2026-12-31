import Foundation

/// A local Markdown note template discovered inside the workspace `Templates/` folder.
public struct LeafspanNoteTemplate: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let url: URL
    public let name: String
    public let relativePath: String

    public init(url: URL, relativePath: String) {
        let standardized = url.standardizedFileURL
        self.id = standardized.path
        self.url = standardized
        self.name = standardized.deletingPathExtension().lastPathComponent
        self.relativePath = relativePath
    }
}

/// Substitution context for rendering `{{variable}}` placeholders in a note template.
public struct LeafspanTemplateContext: Equatable, Sendable {
    public let title: String
    public let date: Date
    public let timeZone: TimeZone
    public let locale: Locale
    public let extraVariables: [String: String]

    public init(
        title: String,
        date: Date = Date(),
        timeZone: TimeZone = .current,
        locale: Locale = .current,
        extraVariables: [String: String] = [:]
    ) {
        self.title = title
        self.date = date
        self.timeZone = timeZone
        self.locale = locale
        self.extraVariables = extraVariables
    }
}

public enum LeafspanTemplateError: Error, LocalizedError, Equatable, Sendable {
    case outsideWorkspace
    case unreadableTemplate
    case invalidDestination

    public var errorDescription: String? {
        localizedDescription(for: .resolve())
    }

    public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
        switch self {
        case .outsideWorkspace:
            return language.localized(
                en: "Template or target directory is outside the active workspace.",
                zh: "模板或目标目录位于当前工作区之外。",
                ja: "テンプレートまたは保存先フォルダが現在のワークスペース外にあります。"
            )
        case .unreadableTemplate:
            return language.localized(
                en: "Could not read template file.",
                zh: "无法读取模板文件。",
                ja: "テンプレートファイルを読み取れませんでした。"
            )
        case .invalidDestination:
            return language.localized(
                en: "Could not create note from template at the destination.",
                zh: "无法在目标位置从模板创建笔记。",
                ja: "指定された場所にテンプレートからノートを作成できませんでした。"
            )
        }
    }
}

/// Local-first `Templates/` folder discovery, rendering, and note creation shared by macOS and iPadOS.
public enum LeafspanTemplateKit {
    public static let defaultFolderName = "Templates"
    private static let maxTemplateBytes = 512 * 1024

    /// Returns the workspace `Templates/` directory (reusing `templates/` if it already exists).
    public static func templatesDirectory(in workspaceRoot: URL, fileManager: FileManager = .default) -> URL {
        let standardizedRoot = workspaceRoot.standardizedFileURL
        let preferred = standardizedRoot.appendingPathComponent(defaultFolderName, isDirectory: true)
        let lowercase = standardizedRoot.appendingPathComponent("templates", isDirectory: true)
        var isDir: ObjCBool = false
        if let entries = try? fileManager.contentsOfDirectory(atPath: standardizedRoot.path) {
            if entries.contains(defaultFolderName),
               fileManager.fileExists(atPath: preferred.path, isDirectory: &isDir),
               isDir.boolValue {
                return preferred
            }
            isDir = false
            if entries.contains("templates"),
               fileManager.fileExists(atPath: lowercase.path, isDirectory: &isDir),
               isDir.boolValue {
                return lowercase
            }
        }
        isDir = false
        if fileManager.fileExists(atPath: preferred.path, isDirectory: &isDir), isDir.boolValue {
            return preferred
        }
        isDir = false
        if fileManager.fileExists(atPath: lowercase.path, isDirectory: &isDir), isDir.boolValue {
            return lowercase
        }
        return preferred
    }

    /// Discovers local Markdown templates inside `Templates/`, enforcing workspace containment and dataless checks.
    public static func discoverTemplates(
        in workspaceRoot: URL,
        maxTemplates: Int = 100,
        fileManager: FileManager = .default
    ) -> [LeafspanNoteTemplate] {
        let rootPath = workspaceRoot.standardizedFileURL.path
        let canonicalRootPath = workspaceRoot.resolvingSymlinksInPath().standardizedFileURL.path
        let folder = templatesDirectory(in: workspaceRoot, fileManager: fileManager)

        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else {
            return []
        }

        // Ensure the Templates folder itself is not a symlink escaping the workspace.
        guard LeafspanSearchFileAccess.fileStampIfContained(
            folder,
            inRootPath: rootPath,
            canonicalRootPath: canonicalRootPath
        ) != nil else {
            return []
        }

        let ignoreRules = LeafspanIgnoreRules.load(
            fromWorkspaceRoot: URL(fileURLWithPath: canonicalRootPath, isDirectory: true),
            fileManager: fileManager
        )
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let canonicalRootPrefix = canonicalRootPath.hasSuffix("/") ? canonicalRootPath : canonicalRootPath + "/"

        guard let enumerator = fileManager.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }

        var discovered: [LeafspanNoteTemplate] = []
        let folderPrefix = folder.standardizedFileURL.path.hasSuffix("/")
            ? folder.standardizedFileURL.path
            : folder.standardizedFileURL.path + "/"

        for case let candidate as URL in enumerator {
            guard discovered.count < maxTemplates else { break }
            let values = try? candidate.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
            let isDir = values?.isDirectory == true
            if values?.isSymbolicLink == true {
                if isDir { enumerator.skipDescendants() }
                continue
            }

            let standardized = candidate.standardizedFileURL
            let workspaceRelativePath: String
            if standardized.path.hasPrefix(rootPrefix) {
                workspaceRelativePath = String(standardized.path.dropFirst(rootPrefix.count))
            } else if standardized.path.hasPrefix(canonicalRootPrefix) {
                workspaceRelativePath = String(standardized.path.dropFirst(canonicalRootPrefix.count))
            } else {
                workspaceRelativePath = standardized.lastPathComponent
            }

            if ignoreRules.isIgnored(relativePath: workspaceRelativePath, isDirectory: isDir) {
                if isDir { enumerator.skipDescendants() }
                continue
            }

            guard !isDir, values?.isRegularFile == true else { continue }
            let ext = candidate.pathExtension.lowercased()
            guard ext == "md" || ext == "markdown" else { continue }
            guard let stamp = LeafspanSearchFileAccess.fileStampIfContained(
                standardized,
                inRootPath: rootPath,
                canonicalRootPath: canonicalRootPath
            ) else {
                continue
            }
            guard stamp.size <= Int64(maxTemplateBytes),
                  !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: standardized, fileManager: fileManager) else {
                continue
            }
            let relative: String
            if standardized.path.hasPrefix(folderPrefix) {
                relative = String(standardized.path.dropFirst(folderPrefix.count))
            } else {
                relative = standardized.lastPathComponent
            }
            discovered.append(LeafspanNoteTemplate(url: standardized, relativePath: relative))
        }

        return discovered.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// Renders built-in and custom `{{variable}}` placeholders while preserving unknown `{{...}}` tokens.
    public static func render(templateContent: String, context: LeafspanTemplateContext) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = context.timeZone

        dateFormatter.dateFormat = "yyyy-MM-dd"
        let dateString = dateFormatter.string(from: context.date)

        dateFormatter.dateFormat = "HH:mm"
        let timeString = dateFormatter.string(from: context.date)

        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm"
        let dateTimeString = dateFormatter.string(from: context.date)

        dateFormatter.dateFormat = "yyyy"
        let yearString = dateFormatter.string(from: context.date)

        dateFormatter.dateFormat = "MM"
        let monthString = dateFormatter.string(from: context.date)

        dateFormatter.dateFormat = "dd"
        let dayString = dateFormatter.string(from: context.date)

        let weekdayFormatter = DateFormatter()
        weekdayFormatter.locale = context.locale
        weekdayFormatter.timeZone = context.timeZone
        weekdayFormatter.dateFormat = "EEEE"
        let weekdayString = weekdayFormatter.string(from: context.date)

        var variables: [String: String] = [
            "title": context.title,
            "date": dateString,
            "time": timeString,
            "datetime": dateTimeString,
            "year": yearString,
            "month": monthString,
            "day": dayString,
            "weekday": weekdayString
        ]
        for (key, value) in context.extraVariables {
            variables[key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] = value
        }

        // Scan for `{{ key }}` tokens and replace known keys only.
        var output = ""
        output.reserveCapacity(templateContent.count + 64)
        var cursor = templateContent.startIndex

        while cursor < templateContent.endIndex {
            guard let openRange = templateContent.range(of: "{{", range: cursor..<templateContent.endIndex) else {
                output.append(contentsOf: templateContent[cursor...])
                break
            }
            output.append(contentsOf: templateContent[cursor..<openRange.lowerBound])

            guard let closeRange = templateContent.range(of: "}}", range: openRange.upperBound..<templateContent.endIndex) else {
                output.append(contentsOf: templateContent[openRange.lowerBound...])
                break
            }

            let rawKey = String(templateContent[openRange.upperBound..<closeRange.lowerBound])
            let normalizedKey = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let replacement = variables[normalizedKey] {
                output.append(replacement)
            } else {
                output.append(contentsOf: templateContent[openRange.lowerBound..<closeRange.upperBound])
            }
            cursor = closeRange.upperBound
        }

        return output
    }

    /// Creates a new Markdown note from `template` in `targetDirectory` with deduplicated filename and atomic write.
    @discardableResult
    public static func createNote(
        from template: LeafspanNoteTemplate,
        in targetDirectory: URL,
        workspaceRoot: URL,
        title: String,
        date: Date = Date(),
        timeZone: TimeZone = .current,
        locale: Locale = .current,
        extraVariables: [String: String] = [:],
        fileManager: FileManager = .default
    ) throws -> URL {
        let rootPath = workspaceRoot.standardizedFileURL.path
        let canonicalRootPath = workspaceRoot.resolvingSymlinksInPath().standardizedFileURL.path

        let templateStandardized = template.url.standardizedFileURL
        if !fileManager.fileExists(atPath: templateStandardized.path),
           !isSymbolicLink(at: templateStandardized, fileManager: fileManager),
           LeafspanCloudFileInspector.hasEvictedPlaceholder(at: templateStandardized, fileManager: fileManager) {
            let parentDir = templateStandardized.deletingLastPathComponent()
            let parentIsRoot = parentDir.path == rootPath || parentDir.path == canonicalRootPath
            if !parentIsRoot,
               LeafspanSearchFileAccess.fileStampIfContained(
                parentDir,
                inRootPath: rootPath,
                canonicalRootPath: canonicalRootPath
               ) == nil {
                throw LeafspanTemplateError.outsideWorkspace
            }
            throw LeafspanTemplateError.unreadableTemplate
        }

        guard LeafspanSearchFileAccess.fileStampIfContained(
            templateStandardized,
            inRootPath: rootPath,
            canonicalRootPath: canonicalRootPath
        ) != nil else {
            throw LeafspanTemplateError.outsideWorkspace
        }

        let targetStandardized = targetDirectory.standardizedFileURL
        let targetIsRoot = targetStandardized.path == rootPath || targetStandardized.path == canonicalRootPath
        if !targetIsRoot {
            guard LeafspanSearchFileAccess.fileStampIfContained(
                targetStandardized,
                inRootPath: rootPath,
                canonicalRootPath: canonicalRootPath
            ) != nil else {
                throw LeafspanTemplateError.outsideWorkspace
            }
        }

        guard !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: template.url, fileManager: fileManager),
              let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: template.url, fileManager: fileManager),
              case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
            throw LeafspanTemplateError.unreadableTemplate
        }

        let cleanedTitle = sanitizeFilenameStem(title.isEmpty ? template.name : title)
        let context = LeafspanTemplateContext(
            title: cleanedTitle,
            date: date,
            timeZone: timeZone,
            locale: locale,
            extraVariables: extraVariables
        )
        let rendered = render(templateContent: decoded.textNormalizedLF, context: context)
        let finalContent = LeafspanLineEnding.apply(decoded.originalLineEnding, to: rendered)
        let destination = uniqueMarkdownURL(stem: cleanedTitle, in: targetStandardized, fileManager: fileManager)

        guard let outputData = finalContent.data(using: .utf8) else {
            throw LeafspanTemplateError.invalidDestination
        }
        try LeafspanCoordinatedFileIO.coordinatedWrite(outputData, to: destination, fileManager: fileManager)
        return destination
    }

    /// Seeds localized starter templates (EN/ZH/JA) into `Templates/` without overwriting any existing files.
    @discardableResult
    public static func seedStarterTemplates(
        in workspaceRoot: URL,
        preferChinese: Bool,
        fileManager: FileManager = .default
    ) throws -> [URL] {
        try seedStarterTemplates(
            in: workspaceRoot,
            language: preferChinese ? .simplifiedChinese : .english,
            fileManager: fileManager
        )
    }

    /// Seeds localized starter templates (EN/ZH/JA) into `Templates/` without overwriting any existing files.
    @discardableResult
    public static func seedStarterTemplates(
        in workspaceRoot: URL,
        language: LeafspanStudyLanguage = .resolve(),
        fileManager: FileManager = .default
    ) throws -> [URL] {
        let rootPath = workspaceRoot.standardizedFileURL.path
        let canonicalRootPath = workspaceRoot.resolvingSymlinksInPath().standardizedFileURL.path
        let folder = templatesDirectory(in: workspaceRoot, fileManager: fileManager)
        var isDir: ObjCBool = false
        let exists = fileManager.fileExists(atPath: folder.path, isDirectory: &isDir)
        if exists || isSymbolicLink(at: folder, fileManager: fileManager) {
            guard exists, isDir.boolValue,
                  LeafspanSearchFileAccess.fileStampIfContained(
                    folder,
                    inRootPath: rootPath,
                    canonicalRootPath: canonicalRootPath
                  ) != nil else {
                throw LeafspanTemplateError.outsideWorkspace
            }
        } else {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        let templates: [(filename: String, content: String)]
        switch language {
        case .simplifiedChinese:
            templates = [
                (
                    "每日记录.md",
                    """
                    ---
                    title: "{{title}}"
                    date: {{date}}
                    tags: [daily]
                    status: active
                    ---

                    # {{date}} {{weekday}}

                    ## 今日重点
                    - [ ] 

                    ## 随记与想法
                    - 

                    ## 复盘
                    - 
                    """
                ),
                (
                    "读书与论文笔记.md",
                    """
                    ---
                    title: "{{title}}"
                    date: {{date}}
                    tags: [reading, study]
                    status: draft
                    ---

                    # {{title}}

                    ## 核心问题与结论
                    - 

                    ## 关键引文与证据
                    - 

                    ## 延伸思考
                    - 
                    """
                ),
                (
                    "会议纪要.md",
                    """
                    ---
                    title: "{{title}}"
                    date: {{date}}
                    tags: [meeting]
                    status: active
                    ---

                    # {{title}}

                    - 时间：{{datetime}}
                    - 参与人：

                    ## 讨论要点
                    - 

                    ## 结论与行动项
                    - [ ] 
                    """
                )
            ]
        case .japanese:
            templates = [
                (
                    "デイリーノート.md",
                    """
                    ---
                    title: "{{title}}"
                    date: {{date}}
                    tags: [daily]
                    status: active
                    ---

                    # {{date}} ({{weekday}})

                    ## 今日の最優先事項
                    - [ ] 

                    ## メモ＆気づき
                    - 

                    ## ふりかえり
                    - 
                    """
                ),
                (
                    "読書・論文ノート.md",
                    """
                    ---
                    title: "{{title}}"
                    date: {{date}}
                    tags: [reading, study]
                    status: draft
                    ---

                    # {{title}}

                    ## 核心となる問いと要点
                    - 

                    ## 主な引用と根拠
                    - 

                    ## 残る疑問・発展メモ
                    - 
                    """
                ),
                (
                    "議事録.md",
                    """
                    ---
                    title: "{{title}}"
                    date: {{date}}
                    tags: [meeting]
                    status: active
                    ---

                    # {{title}}

                    - 日時：{{datetime}}
                    - 参加者：

                    ## 議論の要点
                    - 

                    ## 決定事項＆アクション
                    - [ ] 
                    """
                )
            ]
        case .english:
            templates = [
                (
                    "Daily Note.md",
                    """
                    ---
                    title: "{{title}}"
                    date: {{date}}
                    tags: [daily]
                    status: active
                    ---

                    # {{date}} ({{weekday}})

                    ## Top Priorities
                    - [ ] 

                    ## Notes & Capture
                    - 

                    ## Reflection
                    - 
                    """
                ),
                (
                    "Reading & Paper Note.md",
                    """
                    ---
                    title: "{{title}}"
                    date: {{date}}
                    tags: [reading, study]
                    status: draft
                    ---

                    # {{title}}

                    ## Core Question & Takeaways
                    - 

                    ## Key Quotes & Citations
                    - 

                    ## Open Questions
                    - 
                    """
                ),
                (
                    "Meeting Notes.md",
                    """
                    ---
                    title: "{{title}}"
                    date: {{date}}
                    tags: [meeting]
                    status: active
                    ---

                    # {{title}}

                    - Date: {{datetime}}
                    - Attendees:

                    ## Discussion
                    - 

                    ## Decisions & Action Items
                    - [ ] 
                    """
                )
            ]
        }

        var created: [URL] = []
        for item in templates {
            let fileURL = folder.appendingPathComponent(item.filename)
            let placeholderURL = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: fileURL)
            if !fileManager.fileExists(atPath: fileURL.path),
               !isSymbolicLink(at: fileURL, fileManager: fileManager),
               !fileManager.fileExists(atPath: placeholderURL.path) {
                try LeafspanCoordinatedFileIO.coordinatedWrite(
                    Data(item.content.utf8),
                    to: fileURL,
                    fileManager: fileManager
                )
                created.append(fileURL)
            }
        }
        return created
    }

    // MARK: - Helpers

    private static func isSymbolicLink(at url: URL, fileManager: FileManager) -> Bool {
        if let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]),
           values.isSymbolicLink == true {
            return true
        }
        if let attrs = try? fileManager.attributesOfItem(atPath: url.path),
           let type = attrs[.type] as? FileAttributeType,
           type == .typeSymbolicLink {
            return true
        }
        return false
    }

    private static func sanitizeFilenameStem(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = trimmed.components(separatedBy: forbidden).joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return cleaned.isEmpty ? "Untitled" : cleaned
    }

    private static func uniqueMarkdownURL(stem: String, in directory: URL, fileManager: FileManager) -> URL {
        var candidate = directory.appendingPathComponent("\(stem).md")
        var suffix = 2
        while fileManager.fileExists(atPath: candidate.path)
            || isSymbolicLink(at: candidate, fileManager: fileManager)
            || fileManager.fileExists(atPath: LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: candidate).path) {
            candidate = directory.appendingPathComponent("\(stem) \(suffix).md")
            suffix += 1
        }
        return candidate
    }
}
