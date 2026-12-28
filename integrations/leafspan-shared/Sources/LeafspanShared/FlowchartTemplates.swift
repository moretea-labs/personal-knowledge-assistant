import Foundation

/// Curated Mermaid diagram templates for one-click insertion into Markdown notes.
public enum LeafspanMermaidTemplate: String, CaseIterable, Identifiable, Sendable {
    case flowchart
    case sequence
    case architecture
    case state
    case mindmap

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .flowchart: return "arrow.triangle.branch"
        case .sequence: return "arrow.left.arrow.right"
        case .architecture: return "square.stack.3d.up"
        case .state: return "circle.hexagonpath"
        case .mindmap: return "point.3.connected.trianglepath.dotted"
        }
    }

    public func localizedTitle(chinese: Bool) -> String {
        switch self {
        case .flowchart: return chinese ? "流程图 (Flowchart)" : "Flowchart"
        case .sequence: return chinese ? "时序图 (Sequence)" : "Sequence Diagram"
        case .architecture: return chinese ? "系统架构图 (Architecture)" : "System Architecture"
        case .state: return chinese ? "状态机图 (State)" : "State Diagram"
        case .mindmap: return chinese ? "思维导图 (Mind Map)" : "Mind Map"
        }
    }

    public func markdownSnippet(chinese: Bool) -> String {
        switch self {
        case .flowchart:
            if chinese {
                return """
                ```mermaid
                flowchart TD
                    A([开始]) --> B[核心步骤]
                    B --> C{是否满足条件?}
                    C -->|是| D([完成])
                    C -->|否| E[调整并重试]
                    E --> B
                ```
                """
            }
            return """
            ```mermaid
            flowchart TD
                A([Start]) --> B[Process Step]
                B --> C{Condition Met?}
                C -->|Yes| D([Done])
                C -->|No| E[Adjust & Retry]
                E --> B
            ```
            """
        case .sequence:
            if chinese {
                return """
                ```mermaid
                sequenceDiagram
                    actor U as 用户
                    participant A as 客户端
                    participant S as 服务端
                    U->>A: 发起操作
                    A->>S: 提交请求
                    S-->>A: 返回结果
                    A-->>U: 更新界面
                ```
                """
            }
            return """
            ```mermaid
            sequenceDiagram
                actor U as User
                participant A as Client
                participant S as Server
                U->>A: Trigger Action
                A->>S: Send Request
                S-->>A: Return Response
                A-->>U: Render Update
            ```
            """
        case .architecture:
            if chinese {
                return """
                ```mermaid
                flowchart LR
                    Client[客户端] --> Gateway[网关层]
                    Gateway --> Service[业务服务]
                    Service --> Store[(本地/云端存储)]
                ```
                """
            }
            return """
            ```mermaid
            flowchart LR
                Client[Client] --> Gateway[Gateway]
                Gateway --> Service[Core Service]
                Service --> Store[(Storage)]
            ```
            """
        case .state:
            if chinese {
                return """
                ```mermaid
                stateDiagram-v2
                    [*] --> 草稿
                    草稿 --> 进行中: 开始执行
                    进行中 --> 已完成: 验收通过
                    进行中 --> 草稿: 回退修改
                    已完成 --> [*]
                ```
                """
            }
            return """
            ```mermaid
            stateDiagram-v2
                [*] --> Draft
                Draft --> InProgress: Start
                InProgress --> Done: Verified
                InProgress --> Draft: Revise
                Done --> [*]
            ```
            """
        case .mindmap:
            if chinese {
                return """
                ```mermaid
                mindmap
                  root((核心主题))
                    分支一
                      关键点 A
                      关键点 B
                    分支二
                      关键点 C
                ```
                """
            }
            return """
            ```mermaid
            mindmap
              root((Central Topic))
                Branch One
                  Key Point A
                  Key Point B
                Branch Two
                  Key Point C
            ```
            """
        }
    }
}

/// Cross-document wikilink / embed builder and interactive flowchart `.leafnote`
/// package creator for seamless Markdown <-> Flowchart <-> PDF <-> Handwritten linkage.
public enum LeafspanCrossDocumentLinkBuilder {
    public static func wikilink(for targetURL: URL) -> String {
        let ext = targetURL.pathExtension.lowercased()
        let filename = targetURL.lastPathComponent
        switch ext {
        case "leafnote":
            return "![[\(filename)]]"
        case "md", "markdown":
            return "[[\(targetURL.deletingPathExtension().lastPathComponent)]]"
        default:
            return "[[\(filename)]]"
        }
    }

    public static func createEmbeddedFlowchartPackage(
        baseTitle: String,
        in directory: URL,
        chinese: Bool = false,
        fileManager: FileManager = .default
    ) async throws -> URL {
        let safeDirectory = try validateWritableDirectory(directory, fileManager: fileManager)
        let fallback = chinese ? "流程图" : "Flowchart"
        let candidate = uniqueLeafnotePackageURL(
            baseTitle: baseTitle,
            fallbackTitle: fallback,
            in: safeDirectory,
            fileManager: fileManager
        )

        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let canvasSize = LeafspanInkPaperPreset.infinite.canvasSize(orientation: .landscape)
        let labels = chinese
            ? LeafspanHandwrittenStarterTemplate.Labels(
                start: "开始",
                process: "处理步骤",
                decision: "条件判断?",
                done: "完成",
                retry: "重试",
                yes: "是",
                no: "否",
                cuesAndQuestions: "线索与问题",
                notes: "笔记",
                summary: "总结"
            )
            : LeafspanHandwrittenStarterTemplate.Labels.english

        let starter = LeafspanHandwrittenStarterTemplate.starterDiagram(
            for: .flowchart,
            pageID: pageID,
            canvasSize: canvasSize,
            labels: labels
        )

        let descriptor = makeInfiniteLeafnoteDescriptor(
            pageID: pageID,
            canvasSize: canvasSize,
            nodes: starter.nodes,
            connectors: starter.connectors
        )

        let store = LeafspanInkPackageStore(rootURL: candidate)
        try await store.createDocument(descriptor)
        return candidate
    }

    /// Validates that `directory` is an existing non-symlink directory (or creates
    /// it safely when absent without traversing symlinks or evicted placeholders).
    static func validateWritableDirectory(
        _ directory: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        let target = directory.standardizedFileURL
        if LeafspanPathSecurity.isSymbolicLink(at: target, fileManager: fileManager) {
            throw CocoaError(.fileWriteNoPermission)
        }
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: target.path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue else {
                throw CocoaError(.fileWriteFileExists)
            }
            return target
        }
        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: target, fileManager: fileManager) {
            throw CocoaError(.fileWriteFileExists)
        }
        try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
            at: target,
            withIntermediateDirectories: true,
            fileManager: fileManager
        )
        return target
    }

    static func uniqueLeafnotePackageURL(
        baseTitle: String,
        fallbackTitle: String,
        in directory: URL,
        fileManager: FileManager
    ) -> URL {
        var cleaned = baseTitle
            .replacingOccurrences(of: "\0", with: "")
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip leading dots/spaces so package names like "." / ".." / ".hidden" never create hidden dotfiles.
        while let first = cleaned.first, first == "." || first.isWhitespace {
            cleaned.removeFirst()
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        let sanitized = cleaned.isEmpty ? fallbackTitle : cleaned
        var candidate = directory.appendingPathComponent("\(sanitized).leafnote", isDirectory: true)
        var suffix = 2
        while LeafspanCoordinatedFileIO.hasExistingItemOrPlaceholder(at: candidate, fileManager: fileManager) {
            candidate = directory.appendingPathComponent("\(sanitized) \(suffix).leafnote", isDirectory: true)
            suffix += 1
        }
        return candidate
    }

    static func makeInfiniteLeafnoteDescriptor(
        pageID: LeafspanInkPageID,
        canvasSize: LeafspanInkCanvasSize,
        nodes: [LeafspanCanvasNode],
        connectors: [LeafspanCanvasConnector]
    ) -> LeafspanInkDocumentDescriptor {
        LeafspanInkDocumentDescriptor(
            canvasMode: .infinite,
            paperPreset: .infinite,
            orientation: .landscape,
            pages: [
                LeafspanInkPageDescriptor(
                    id: pageID,
                    coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: canvasSize)
                )
            ],
            layers: [
                LeafspanInkLayerDescriptor(
                    id: LeafspanInkLayerID(rawValue: "layer-page-1"),
                    pageID: pageID
                )
            ],
            nodes: nodes,
            connectors: connectors
        )
    }
}
