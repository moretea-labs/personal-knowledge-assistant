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

    public func localizedTitle(language: LeafspanStudyLanguage) -> String {
        switch (self, language) {
        case (.flowchart, .english): return "Flowchart"
        case (.flowchart, .simplifiedChinese): return "流程图 (Flowchart)"
        case (.flowchart, .japanese): return "フローチャート (Flowchart)"
        case (.sequence, .english): return "Sequence Diagram"
        case (.sequence, .simplifiedChinese): return "时序图 (Sequence)"
        case (.sequence, .japanese): return "シーケンス図 (Sequence)"
        case (.architecture, .english): return "System Architecture"
        case (.architecture, .simplifiedChinese): return "系统架构图 (Architecture)"
        case (.architecture, .japanese): return "システム構成図 (Architecture)"
        case (.state, .english): return "State Diagram"
        case (.state, .simplifiedChinese): return "状态机图 (State)"
        case (.state, .japanese): return "状態遷移図 (State)"
        case (.mindmap, .english): return "Mind Map"
        case (.mindmap, .simplifiedChinese): return "思维导图 (Mind Map)"
        case (.mindmap, .japanese): return "マインドマップ (Mind Map)"
        }
    }

    public func localizedTitle(chinese: Bool) -> String {
        localizedTitle(language: chinese ? .simplifiedChinese : .english)
    }

    public static func menuTitle(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return "Mermaid Diagram Templates"
        case .simplifiedChinese: return "Mermaid 流程图模板"
        case .japanese: return "Mermaid 図テンプレート"
        }
    }

    public func markdownSnippet(language: LeafspanStudyLanguage) -> String {
        switch (self, language) {
        case (.flowchart, .simplifiedChinese):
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
        case (.flowchart, .japanese):
            return """
            ```mermaid
            flowchart TD
                A([開始]) --> B[処理ステップ]
                B --> C{条件を満たす?}
                C -->|はい| D([完了])
                C -->|いいえ| E[調整して再試行]
                E --> B
            ```
            """
        case (.flowchart, .english):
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
        case (.sequence, .simplifiedChinese):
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
        case (.sequence, .japanese):
            return """
            ```mermaid
            sequenceDiagram
                actor U as ユーザー
                participant A as クライアント
                participant S as サーバー
                U->>A: 操作を実行
                A->>S: リクエスト送信
                S-->>A: レスポンス返却
                A-->>U: 画面を更新
            ```
            """
        case (.sequence, .english):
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
        case (.architecture, .simplifiedChinese):
            return """
            ```mermaid
            flowchart LR
                Client[客户端] --> Gateway[网关层]
                Gateway --> Service[业务服务]
                Service --> Store[(本地/云端存储)]
            ```
            """
        case (.architecture, .japanese):
            return """
            ```mermaid
            flowchart LR
                Client[クライアント] --> Gateway[ゲートウェイ]
                Gateway --> Service[コアサービス]
                Service --> Store[(ローカル/クラウド保存)]
            ```
            """
        case (.architecture, .english):
            return """
            ```mermaid
            flowchart LR
                Client[Client] --> Gateway[Gateway]
                Gateway --> Service[Core Service]
                Service --> Store[(Storage)]
            ```
            """
        case (.state, .simplifiedChinese):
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
        case (.state, .japanese):
            return """
            ```mermaid
            stateDiagram-v2
                [*] --> 下書き
                下書き --> 進行中: 開始
                進行中 --> 完了: 承認済み
                進行中 --> 下書き: 差し戻し
                完了 --> [*]
            ```
            """
        case (.state, .english):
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
        case (.mindmap, .simplifiedChinese):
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
        case (.mindmap, .japanese):
            return """
            ```mermaid
            mindmap
              root((中心テーマ))
                ブランチ 1
                  ポイント A
                  ポイント B
                ブランチ 2
                  ポイント C
            ```
            """
        case (.mindmap, .english):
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

    public func markdownSnippet(chinese: Bool) -> String {
        markdownSnippet(language: chinese ? .simplifiedChinese : .english)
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
        try await createEmbeddedFlowchartPackage(
            baseTitle: baseTitle,
            in: directory,
            language: chinese ? .simplifiedChinese : .english,
            fileManager: fileManager
        )
    }

    public static func createEmbeddedFlowchartPackage(
        baseTitle: String,
        in directory: URL,
        language: LeafspanStudyLanguage,
        fileManager: FileManager = .default
    ) async throws -> URL {
        let safeDirectory = try validateWritableDirectory(directory, fileManager: fileManager)
        let fallback: String
        switch language {
        case .english: fallback = "Flowchart"
        case .simplifiedChinese: fallback = "流程图"
        case .japanese: fallback = "フローチャート"
        }
        let candidate = uniqueLeafnotePackageURL(
            baseTitle: baseTitle,
            fallbackTitle: fallback,
            in: safeDirectory,
            fileManager: fileManager
        )

        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let canvasSize = LeafspanInkPaperPreset.infinite.canvasSize(orientation: .landscape)
        let labels = LeafspanHandwrittenStarterTemplate.Labels.forLanguage(language)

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
