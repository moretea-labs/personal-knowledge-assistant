import Foundation

enum LeafspanStarterGuideJapaneseContent {
    static func japaneseWelcomeMarkdown(
        pdfFilename: String,
        encodedPDFName: String,
        studyStem: String,
        flowFilename: String,
        shortcutsStem: String,
        showcaseStem: String
    ) -> String {
        """
        # Leafspan へようこそ

        Leafspan は**ローカルファースト**の知識ワークスペースです。デフォルトの**ライブプレビュー**（ワンクリックでクラシックソース切替可）、**オフライン音声クイックキャプチャ**（Mac `⌃⌥Space` / iPhone 長押し録音）、PDF の範囲抜粋、マインドマップ、無限ホワイトボードをすべて自分のフォルダ内の標準ファイルとして保存し、ロックインなしで Mac・iPad・iPhone 間で活用できます。

        ## 1. ワンクリック：Markdown をマインドマップへ
        - ツールバーの**マインドマップ**アイコンをクリックすると、このノートが即座にインタラクティブなマインドマップに展開されます。
        - マインドマップ上で `Tab` で子トピック、`Enter` で兄弟トピックを追加でき、すべての編集はこの Markdown ファイルへリアルタイムに書き戻されます。

        ### なぜプレーンファイル投影なのか？
        - アウトライン・本文・マインドマップが単一の `.md` ファイルを共有し、二重管理が不要
        - MindNode・XMind・OPML とのポータブルな相互変換に対応
        - マインドマップのブランチからリンク付きサブノートを直接作成可能

        ## 2. PDF 精読・注釈・双方向エビデンス引用ループ
        - このフォルダ内の `\(pdfFilename)` を開いて PDF 学習ワークフローを体験できます：
          - **ハイライト＆注釈**：4 色のハイライトと学習メモ（iPadOS では下線・取り消し線・付箋・Apple Pencil インク注釈にも対応）。
          - **分割学習＆ドラッグ引用**：学習ノートを並べて開き、PDF の選択テキストをページ番号付き引用として Markdown へ直接取り込めます。
          - **原文へワンクリックジャンプ**：[[`\(studyStem)`]] を開くか、この参照 [p.1][pdf-1] をクリックしてサンプル PDF の 1 ページ目へ直接移動できます。
          - **ハイライト一括書き出し（Pro）**：すべての PDF ハイライトとメモをワンクリックで構造化 Markdown 要約に書き出せます。

        > エビデンス連動学習：Markdown ノートに書いたすべての洞察が、元の PDF の正確なページと箇所に紐づいたまま残ります。[p.1][pdf-1]

        ## 3. リッチ Markdown：数式・図解・バックリンク
        すべての書式機能を一覧で確認したい場合は [[`\(showcaseStem)`]] を開いてください。5 種類のコールアウト、区分数式、4 種類の Mermaid 図、3 言語のシンタックスハイライト、揃え付きワイド表を収録しています。

        Leafspan は KaTeX 数式と Mermaid 図を完全オフラインで描画します：

        インライン数式 $E = mc^2$ やブロック数式：

        $$
        \\text{Knowledge} = \\sum_{i=1}^{n} \\text{Evidence}_i \\times \\text{Synthesis}_i
        $$

        ```mermaid
        flowchart LR
            A[PDF ハイライト] --> B[Markdown 学習ノート]
            B <--> C[マインドマップ投影]
            B <--> D[ホワイトボード]
        ```

        - Markdown 内で `/flow`・`/seq`・`/arch`・`/canvas`・`/link` と入力すると、テンプレートやドキュメント間リンクを即座に挿入できます。Mermaid や数式ブロックは全画面拡大・書き出しに対応し、任意の Mermaid 図をドラッグ可能な `.leafnote` ホワイトボードへ変換できます（Pro）。
        - ネイティブ **GFM コールアウト**、**脚注**[^1]、**揃え付きテーブルプレビュー**が Mac・iPad・iPhone のライブプレビューで一貫して描画されます。
        - `[[ノート名]]` でノート同士をリンクし、YAML タグをビジュアル管理しながら**バックリンク**と**ローカル知識グラフ**を探索できます。
        - ファイル名変更や移動を行っても、ワークスペース内のリンクは自動的に保たれます。

        > [!TIP]
        > 引用ブロック内に `[!NOTE]`・`[!TIP]`・`[!IMPORTANT]`・`[!WARNING]`・`[!CAUTION]` を書くだけで、カーソルが離れた瞬間に見やすいセマンティックコールアウトカードとして描画されます。

        ## 4. 統合分割ビュー＆無限ホワイトボード
        - **統合分割ビュー**：Mac では `⌘\\` で編集＋プレビュー／マインドマップ＋ソース／PDF 学習を切り替え、サイドバーで [[`\(shortcutsStem)`]] を **`⌥ + クリック`** すると隣に並べて開けます。iPad ではドキュメントバーの分割ボタンを使います。
        - **フローチャートホワイトボード**：`\(flowFilename)` を開いて手描き風シェイプ、ドラッグ接続ハンドル、4 種類の全体テーマを体験できます（iPad では Apple Pencil 手書きと Markdown への OCR 変換にも対応）。

        | ワークフロー | 入口 | ショートカット (Mac) |
        | --- | --- | --- |
        | クイックオープン | 左下の検索アイコン | `⌘P` |
        | 全文検索（追加ローカルライブラリ含む） | グローバル検索 | `⌘⇧F` |
        | 分割ビュー／PDF 学習の切替 | ツールバーの分割ビューボタン | `⌘\\` |
        | ヘルプ＆ショートカットセンター | 左下の `?` またはヘルプメニュー | `⌘/` |

        - [x] このガイドをマインドマップ表示に切り替えてみる
        - [ ] `\(pdfFilename)` を開き、ハイライトを追加して [[`\(studyStem)`]] へ引用してみる
        - [ ] `\(flowFilename)` を開いて図全体のスタイルテーマを切り替えるか、下の埋め込みカードをタップする：

        ![[\(flowFilename)#page-1|プロダクト思考フロー]]

        > ヒント：このスタートガイドは独立したサブフォルダに作成されているため、確認後はいつでも安全に削除できます。

        [pdf-1]: \(encodedPDFName)#page=1
        [^1]: 脚注参照と定義は macOS・iPadOS・iPhone のライブプレビューで軽やかなインラインスタイル付きで即時描画されます。
        """
            .replacingOccurrences(of: "[[`", with: "[[")
            .replacingOccurrences(of: "`]]", with: "]]")
    }

    static func japaneseStudyNoteMarkdown(
        welcomeStem: String,
        shortcutsStem: String,
        pdfFilename: String,
        encodedPDFName: String
    ) -> String {
        """
        # PDF 学習ノート（サンプル）

        概要に戻る：[[\(welcomeStem)]] · ショートカット：[[\(shortcutsStem)]]

        このノートは Leafspan の **PDF ↔ Markdown 双方向エビデンスループ** のサンプルです。下のページ参照タグをクリックすると、`\(pdfFilename)` の該当ページへ直接ジャンプできます。

        ## 1 ページ目の抜粋：ローカルファーストの学習ループ

        > Leafspan は標準 Markdown、PDF、ホワイトボードを 1 つのローカルフォルダに統合し、すべてのハイライトを検索・検証可能な長期知識へと変えます。[p.1][pdf-1]

        - **学習メモ**：独自データベースへのインポートは不要で、元ファイルは常に自分の手元に残ります。分割ビューで論文を読みながら隣に要約をまとめられます。

        ## 2 ページ目の抜粋：断片ハイライトから構造化アウトプットへ

        > ページ紐づけ引用、PDF 上の引用済み領域ハイライト、ワンクリック注釈書き出しにより、散らばった読書マークを構造化ノートやマインドマップへ素早く昇華できます。[p.2][pdf-2]

        - **試してみよう**：
          1. このノートと並べて `\(pdfFilename)` を開きます。
          2. 2 ページ目の好きな一文を選択し、ハイライト色と短いコメントを付けます。
          3. **学習ノートに追加**（Mac では Markdown エディタへ直接ドラッグも可）を実行し、自動生成された引用リンクを確認します。

        [pdf-1]: \(encodedPDFName)#page=1
        [pdf-2]: \(encodedPDFName)#page=2
        """
    }

    static func japaneseShortcutsMarkdown(
        welcomeStem: String,
        studyStem: String
    ) -> String {
        """
        # ショートカット＆応用ワークフロー

        概要に戻る：[[\(welcomeStem)]] · PDF 学習サンプル：[[\(studyStem)]]

        ## 1. ナビゲーション＆統合分割ビュー（Mac）
        - `⌘P`：任意のノート・PDF・ホワイトボードをクイックオープン
        - `⌘⇧F`：全文グローバル検索（追加ローカルライブラリを含む）
        - `⌘\\`：分割ビューのスマート切替（編集＋プレビュー／マインドマップ＋ソース／PDF 学習）
        - `⌥⌘\\`：左右の分割ペインを入れ替え
        - サイドバーで `⌥ + クリック`：現在のペインの隣にファイルを開く
        - `⌘/`：ヘルプ＆ショートカットセンターをいつでも表示

        ## 2. PDF 精読＆注釈ワークフロー
        - **ハイライト＆コメント**：PDF のテキストを選択して 4 色ハイライトや学習コメントを追加できます。
        - **Markdown へ引用**：選択ポップオーバーの**学習ノートに追加**、または Mac で選択テキストを Markdown ペインへ直接ドラッグすると `[p.N][pdf-N]` 形式のページ引用が挿入されます。
        - **注釈ドロワー＆書き出し（Pro）**：PDF ノートボタンから全ハイライトを一覧・ジャンプ・削除でき、ワンクリックで Markdown 要約に書き出せます。
        - **iPad Apple Pencil 注釈**：ハイライト・下線・取り消し線・付箋・滑らかな手書きインクに対応し、Pencil 専用モードで指スクロールも快適です。

        ## 3. マインドマップ＆相互変換
        - `Tab` / `↩`：子ノード／兄弟ノードを追加、`⌫`：ブランチを削除
        - **インポート＆書き出し（Pro）**：MindNode（`.mindnode`）・XMind（`.xmind`）・OPML の相互変換とベクター PDF 書き出しに対応。
        - **リンクノート派生**：マインドマップの任意のブランチから双方向リンク付き Markdown ノートを作成できます。

        ## 4. フローチャートホワイトボード（`.leafnote`）
        - **キャンバス／ノードをダブルクリック**：その場で新規ノード作成またはインライン編集
        - `H / V / A`：移動・パン／範囲選択／矢印ツール（Space 長押しでいつでもパン）
        - `R / D / O / T / S`：処理／分岐／開始・終了／テキスト／付箋を素早く追加
        - `Tab`：選択ノードから次のステップを接続生成、`⌥ + ドラッグ`：ノードを複製
        - `⌘0` / `⌘1`：100% リセット／全体表示、Mermaid・PNG・PDF への書き出しに対応
        - **手書き OCR（iPad Pro）**：Apple Pencil の手書きノートを編集可能な Markdown へ変換できます。

        ## 5. コミュニティテーマ＆追加検索ライブラリ
        - **コミュニティ読書テーマ**：外観設定でタイポグラフィや配色をカスタマイズし、テーマパックをインポート／書き出しできます。
        - **追加インデックスライブラリ（Mac Pro）**：検索設定からローカルフォルダを追加すると、組み込み Rust 検索エンジンがアカウント不要でオフライン全文インデックスを構築します。
        """
    }

    static func japaneseShowcaseMarkdown(
        welcomeStem: String,
        flowFilename: String
    ) -> String {
        """
        ---
        tags:
          - Leafspan
          - Showcase
          - Markdown
        ---

        # リッチ書式ショーケース

        概要に戻る：[[\(welcomeStem)]]

        このドキュメントでは Leafspan のオフライン・リッチ Markdown 要素を一覧で確認できます：5 種類のセマンティックコールアウト、インライン／区分数式、4 種類の Mermaid 図、多言語シンタックスハイライト、揃え付きワイド表、ネストされたチェックリスト、埋め込みホワイトボードカード。

        ## 1. 全 5 種類の GFM セマンティックコールアウト

        > [!NOTE]
        > 背景情報や定義、補足リファレンスには NOTE を使用します。

        > [!TIP]
        > `/flow`・`/seq`・`/canvas` と入力すると図解やホワイトボードを瞬時に挿入できます。

        > [!IMPORTANT]
        > すべてのノートとキャンバスはロックインのない標準ローカルファイルとして保存されます。

        > [!WARNING]
        > 高速スクロール中は重い Mermaid 図の描画を一時遅延し、テキスト閲覧の滑らかさを保ちます。

        > [!CAUTION]
        > バックリンクを自動更新するため、ファイルの名前変更や移動はなるべく Leafspan 内で行ってください。

        ## 2. 数式（オフライン KaTeX）

        インライン数式は斜体セリフ体で美しく描画されます：$E = mc^2$、$\\alpha + \\beta = \\gamma$、$O(n \\log n)$。

        区分定義のブロック数式：

        $$
        f(x) = \\begin{cases}
        x^2 + 1 & x \\ge 0 \\\\
        -x + 2 & x < 0
        \\end{cases}
        $$

        ## 3. 4 種類の Mermaid 図

        ### フローチャート

        ```mermaid
        flowchart TD
            A[PDF を読む] --> B{残す価値あり?}
            B -->|はい| C[Markdown ノート]
            B -->|後で| D[音声メモ]
            C --> E[マインドマップ]
            C --> F[.leafnote キャンバス]
        ```

        ### シーケンス図

        ```mermaid
        sequenceDiagram
            participant U as ユーザー
            participant E as エディタ
            participant P as プレビューエンジン
            U->>E: 長文ノートを開く
            E->>P: 先頭から段階的に描画
            P-->>U: 本文を即座に表示
            P->>P: 静止時に図をハイドレート
        ```

        ### 状態遷移図

        ```mermaid
        stateDiagram-v2
            [*] --> 下書き
            下書き --> リンク済み: WikiLink を追加
            リンク済み --> アーカイブ: 引用または書き出し
            アーカイブ --> [*]
        ```

        ### ガントチャート

        ```mermaid
        gantt
            title ナレッジプロジェクト計画
            dateFormat YYYY-MM-DD
            section 調査
            PDF 精読 :a1, 2026-01-01, 5d
            音声メモ整理 :a2, after a1, 3d
            section 統合
            まとめノート執筆 :b1, after a2, 4d
            全体図キャンバス作成 :b2, after b1, 2d
        ```

        ## 4. シンタックスハイライト付きコードブロック

        ```swift
        struct NoteSummary: Identifiable {
            let id: UUID
            let title: String
            let wordCount: Int
        }
        ```

        ```sql
        SELECT folder_name, COUNT(*) AS note_count
        FROM documents
        WHERE updated_at >= DATE('now', '-30 days')
        GROUP BY folder_name
        ORDER BY note_count DESC;
        ```

        ```typescript
        export function formatCitation(file: string, page: number): string {
          return `[p.${page}](${encodeURIComponent(file)}#page=${page})`;
        }
        ```

        ## 5. 揃え付きワイド表とネストされたチェックリスト

        | 機能 | 描画方式 | オフライン | 書き出し | 主な用途 |
        | :--- | :---: | :---: | :---: | :--- |
        | セマンティックコールアウト | ネイティブ | 対応 | Markdown | 要点強調・注意事項 |
        | 数式 | オフライン KaTeX | 対応 | PDF / PNG | 導出・計算量表記 |
        | Mermaid 図 | ローカル SVG | 対応 | PNG / キャンバス | 構成図・時系列 |
        | `.leafnote` キャンバス | ベクター白板 | 対応 | PNG / PDF | 自由な図解・思考整理 |

        - [x] YAML フロントマターのタグを確認
          - [x] 5 種類の GFM コールアウト色とアイコンを確認
          - [x] スクロールしながら 4 種類の Mermaid 図を確認
        - [ ] 任意の Mermaid 図をドラッグ可能なホワイトボードへ変換してみる

        ## 6. 埋め込みホワイトボードカード

        ![[\(flowFilename)#page-1|プロダクト思考フロー]]

        ## 7. リンク種別とホバー比較

        - 外部 Web リンク：[Leafspan 公式サイト](https://moretea-lab.tech)（実線下線・ホバーでブラウザ起動を表示）
        - ワークスペース内リンク：[[\(welcomeStem)|ようこそ概要に戻る]]（破線下線＋ピル背景・ホバーで Leafspan 内遷移を表示）
        - 同一ドキュメント内アンカー：[揃え付きワイド表へジャンプ](#5-揃え付きワイド表とネストされたチェックリスト)（点線下線・ホバーでページ内移動を表示）
        """
    }

    static func japaneseSamplePDFPages() -> [LeafspanStarterGuideKit.SamplePDFPage] {
        [
            LeafspanStarterGuideKit.SamplePDFPage(
                kicker: "LEAFSPAN STARTER SAMPLE · PAGE 1 / 2",
                title: "PDF 精読・注釈・双方向引用サンプル",
                subtitle: "テキスト選択可能な内蔵サンプル PDF です。ここでハイライトや学習メモを付け、Markdown ノートへの引用を試せます。",
                sections: [
                    LeafspanStarterGuideKit.SamplePDFSection(
                        heading: "1. ハイライトと学習メモを試す",
                        paragraphs: [
                            "この一文を選択してみてください：Leafspan は標準 Markdown、PDF、ホワイトボードを 1 つのローカルフォルダに統合し、すべてのハイライトを検索・検証可能な長期知識へと変えます。",
                            "選択バーから 4 色のハイライトを選ぶか、「メモを追加」で気づきを残せます。iPadOS では下線・取り消し線・付箋・Apple Pencil インク注釈も利用できます（Pencil 専用モードで指スクロールも快適です）。"
                        ],
                        callout: "試してみよう：上の文を黄色でハイライトし、PDF ツールバーの「ノート」ボタンから注釈一覧を確認してください。"
                    ),
                    LeafspanStarterGuideKit.SamplePDFSection(
                        heading: "2. 分割学習とドラッグ引用",
                        paragraphs: [
                            "分割ビュー（Mac では ⌘\\）を切り替えるか、この PDF の隣に 03-PDF学習ノートサンプル.md を開くと、左で読みながら右で整理できます。",
                            "「学習ノートに追加」をクリック（Mac では選択テキストを Markdown エディタへ直接ドラッグ）すると、原文へ戻れるページ参照 [p.1][pdf-1] 付きの引用ブロックが挿入されます。"
                        ],
                        callout: nil
                    )
                ],
                footer: "Leafspan · ローカルファースト知識ワークスペース · ページ 1"
            ),
            LeafspanStarterGuideKit.SamplePDFPage(
                kicker: "LEAFSPAN STARTER SAMPLE · PAGE 2 / 2",
                title: "断片ハイライトから構造化知識へ",
                subtitle: "2 ページ目では、ページをまたぐ引用ジャンプ、引用済み領域表示、一括ハイライト書き出し、Mac＋iPad 連携を試せます。",
                sections: [
                    LeafspanStarterGuideKit.SamplePDFSection(
                        heading: "3. エビデンスループと引用済み領域",
                        paragraphs: [
                            "Markdown ノートからこの PDF の箇所を引用すると、[p.2][pdf-2] をクリックするだけでこのページに戻れます。Leafspan は引用済み領域も記録するため、整理済みの箇所が一目で分かります。",
                            "ページ紐づけ引用、PDF 上の引用済み領域ハイライト、ワンクリック注釈書き出しにより、散らばった読書マークを構造化ノートやマインドマップへ素早く昇華できます。"
                        ],
                        callout: "試してみよう：上の文を選択して 03-PDF学習ノートサンプル.md に送り、生成された [p.2] リンクからこのページへ戻ってみましょう。"
                    ),
                    LeafspanStarterGuideKit.SamplePDFSection(
                        heading: "4. ハイライト統合と自然な同期",
                        paragraphs: [
                            "論文や章を読み終えたら、PDF ノートドロワーで全ハイライトを順に振り返れます。Leafspan Pro なら全注釈をワンクリックでリンク付き Markdown 要約へ書き出し、そのままマインドマップで整理できます。",
                            "すべてが標準の .md・.pdf・.leafnote ファイルとして保存されるため、フォルダを iCloud Drive に置くだけで Mac と iPad 間で自然に同期されます。"
                        ],
                        callout: nil
                    )
                ],
                footer: "Leafspan · ローカルファースト知識ワークスペース · ページ 2"
            )
        ]
    }
}
