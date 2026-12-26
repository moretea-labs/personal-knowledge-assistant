# Leafspan 长文档渲染与切换压测基准

> 本文档用于验证 Leafspan 在切换、首屏绘制、滚动与富文本块（表格、Mermaid 流程图、时序图、状态机、公式、代码块）混合排版时的真实体验。

## 1. 首屏概览与核心指标

在知识库应用中，用户感知到的“切换快不快”，通常取决于 **首屏可见文字到达时间（TTFT）** 与 **图表渐进水合期间是否发生跳动（CLS）**。

- [x] 纯文本标题与段落：首屏立即可读
- [x] 宽表格与对齐列：横向与纵向滚动稳定
- [x] Mermaid 流程图 / 时序图 / 状态图：异步渲染，不阻塞主线程文字切换
- [ ] 超长文档底部锚点跳转：从顶部大纲一键跳转无抖动
- [ ] 连续切换 10 次后的 CPU 与内存回落

核心性能公式（首屏耗时与增量布局）：

$$T_{\text{switch}} = T_{\text{io}} + T_{\text{parse\_head}} + T_{\text{layout\_viewport}}, \quad T_{\text{diagram}} \parallel \text{UI Render}$$

当文档字节数 $N > 100\text{ KB}$ 时，如果将全量语法解析、全文正则与 `WKWebView` 图表编译全部串行放在切换完成之前，主线程或首帧就会出现明显停顿；而采用 **首屏文字优先 + 预留高度异步水合** 策略，用户通常可以在 16–50ms 内看到标题和正文。

---

## 2. 切换策略对比表

| 策略 | 首屏文字延迟 | 滚动条稳定性 | Mermaid / 公式体验 | 实现复杂度 | 推荐场景 |
| --- | --- | --- | --- | --- | --- |
| 全量等待解析+图表完成后切换 | 高（随图表数量线性增加） | 最稳定 | 一次到位 | 低 | 短文档（< 5 KB，无图表） |
| 先切文字，图表异步无占位加载 | 极低（16–30ms） | 差（图表展开时剧烈跳动） | 视觉闪烁明显 | 低 | 不推荐作为正式默认 |
| **先切文字 + 首屏解析 + 图表骨架占位** | **极低（16–50ms）** | **高（SVG 缓存或估算高度）** | **平滑淡入** | **中** | **Leafspan 推荐默认** |
| 仅解析一屏内容，后续按滚动分片解析 | 极低 | 中（总高度随滚动变化） | 跳转底部锚点需补解析 | 高 | 百万字级超长日志/小说 |

### 关键权衡说明

1. **为什么不要“只解析一屏”就彻底停止？** 如果用户点击右侧大纲跳到第 8 节，或按 `Cmd+F` 搜索全文，底层仍需要后台完成全量解析；因此正确做法是 **前台先渲染前 N 个段落（约 1.5–2 屏），后台立即继续解析剩余区块**。
2. **如何避免图表加载时内容跳动？** 为每个 `Mermaid` 块按源码哈希缓存上一次渲染后的高度（或 SVG 位图快照），再次切回时直接按真实高度占位，实现“零跳动 + 秒出图”。

---

## 3. 渲染管线流程图（Mermaid Flowchart）

```mermaid
flowchart TD
    A["用户点击侧边栏 .md"] --> B{"命中 noteCache?"}
    B -- "是" --> C["立即读取内存文本"]
    B -- "否" --> D["后台 Task.detached 读取 / iCloud hydration"]
    D --> C
    C --> E{"命中 SnapshotStore?"}
    E -- "是" --> F["首帧直接展示完整快照"]
    E -- "否" --> G["优先解析前 2 屏文本块"]
    G --> H["主线程立即切换首屏文字"]
    G --> I["后台继续解析剩余段落与大纲"]
    H --> J["LazyVStack 渲染可见区域"]
    J --> K{"包含 Mermaid / Math?"}
    K -- "是" --> L["骨架占位 + 异步 WKWebView 水合"]
    K -- "否" --> M["原生 SwiftUI / AppKit 排版"]
    L --> N["缓存高度与渲染结果"]
    I --> O["更新完整大纲与滚动条比例"]
```

---

## 4. 代码实现示例

### 4.1 渐进式快照数据结构（Swift）

```swift
struct ProgressiveMarkdownFrame: Sendable {
    let documentID: String
    let isPartial: Bool
    let visibleSections: [ParsedMarkdownSection]
    let estimatedTotalHeight: CGFloat
    let diagramHeightCache: [Int: CGFloat]

    var canSwitchImmediately: Bool {
        !visibleSections.isEmpty
    }
}
```

### 4.2 图表高度缓存表结构（SQL）

```sql
CREATE TABLE IF NOT EXISTS rich_block_metrics (
    vault_id        TEXT    NOT NULL,
    content_hash    TEXT    NOT NULL,
    theme_mode      TEXT    NOT NULL,
    rendered_width  INTEGER NOT NULL,
    rendered_height REAL    NOT NULL,
    updated_at      INTEGER NOT NULL,
    PRIMARY KEY (vault_id, content_hash, theme_mode, rendered_width)
);
```

### 4.3 异步水合调度（TypeScript 伪代码）

```ts
export interface HydrationJob {
  blockId: string;
  kind: "mermaid" | "math" | "code";
  priority: "viewport" | "nearby" | "idle";
  sourceHash: string;
}

export function scheduleHydration(jobs: HydrationJob[]): HydrationJob[] {
  const rank = { viewport: 0, nearby: 1, idle: 2 };
  return [...jobs].sort((a, b) => rank[a.priority] - rank[b.priority]);
}
```

---

## 5. 文档切换时序图（Mermaid Sequence）

```mermaid
sequenceDiagram
    participant U as 用户
    participant UI as SwiftUI 主线程
    participant Cache as Snapshot / NoteCache
    participant BG as 后台解析队列
    participant WV as Mermaid WKWebView

    U->>UI: 点击长文档
    UI->>Cache: 查询内存缓存 (O(1))
    Cache-->>UI: 返回文本或首屏快照
    UI->>U: 第 1 帧展示标题 + 首屏正文
    UI->>BG: 提交剩余章节解析 + 大纲提取
    UI->>WV: 仅对可见视口内的图表触发渲染
    WV-->>UI: 回传 SVG 真实高度并写入缓存
    BG-->>UI: 回传完整章节与headingTitles
    UI->>U: 静默更新大纲与剩余章节（保持当前滚动位置）
```

---

## 6. 压测场景宽表格

| 编号 | 场景名称 | 文件大小 | 表格数 | 图表数 | 代码块 | 公式 | 预期首屏 | 预期 CPU（闲置） | 验收要点 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| T01 | 纯文本短笔记 | 2 KB | 0 | 0 | 0 | 0 | < 16 ms | < 1% | 无闪烁 |
| T02 | 技术源码索引 | 28 KB | 3 | 1 | 6 | 0 | < 30 ms | < 3% | 大纲同步准确 |
| T03 | 架构设计长文 | 65 KB | 5 | 4 | 8 | 2 | < 50 ms | < 5% | 图表不阻塞正文切换 |
| T04 | 多表数据对比 | 110 KB | 12 | 2 | 4 | 4 | < 60 ms | < 5% | 宽表横向滚动顺滑 |
| T05 | 富媒体+PDF 双栏 | 80 KB | 4 | 3 | 5 | 3 | < 60 ms | < 6% | 分栏滚动独立无卡顿 |
| T06 | iCloud 未下载占位 | 40 KB | 2 | 2 | 2 | 0 | 显示云端下载态 | < 3% | 不误判为性能卡顿 |

---

## 7. 图表生命周期状态机（Mermaid State Diagram）

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Placeholder: 进入渲染列表
    Placeholder --> CachedHit: 命中高度/SVG缓存
    Placeholder --> Hydrating: 进入视口附近
    Hydrating --> Rendered: WKWebView 返回尺寸
    Hydrating --> ErrorFallback: 语法错误 / 超时
    CachedHit --> Hydrating: 主题或宽度变化
    Rendered --> Evicted: 超出缓存上限且远离视口
    Evicted --> Placeholder: 再次滚动接近
    ErrorFallback --> Hydrating: 用户编辑源码
```

---

## 8. 深度排版压力区块

### 8.1 嵌套列表与引用

- 一级条目：文档切换路径上的主线程预算建议控制在 **8ms** 以内
  - 二级条目：避免在 `@MainActor` 执行 `lstat`、`read` 或全量正则
    - 三级条目：仅查内存缓存或 `noteCache` 中的状态位
  - 二级条目：避免在 SwiftUI `body` 计算属性里反复计算全文 `hashValue`
- 一级条目：滚轮与触控板事件应优先交给外层主 `NSScrollView`
  - 内部 `WKWebView` 图表区域在非编辑态不应拦截滚轮
  - 只有展开全屏源码/缩放查看器时才启用独立交互

> **经验法则**：用户对“已经看到文字、图表 0.2 秒后淡入”的容忍度，远高于“点了没反应、白屏或转圈 0.5 秒后全部一次性弹出”。

### 8.2 第二组数学公式

$$H_{\text{est}}(b) = \begin{cases} H_{\text{cache}}(h_b, w) & \text{if cached} \\ \min(520,\; 140 + 18 \cdot L_b) & \text{fallback estimate} \end{cases}$$

其中 $L_b$ 表示 Mermaid 代码块行数，$w$ 表示当前阅读栏宽度量化档位。

### 8.3 大型验收清单

1. **首屏切入检查**：从任意短笔记切换到本文件，记录是否先看到标题与第 1 节文字。
2. **连续往返切换**：在 `02-领域模型与执行状态机` 与本文件之间连续切换 5 次，确认第 2 次起接近瞬时。
3. **快速滚动测试**：从第 1 节一口气滚到第 10 节，经过 4 张 Mermaid 图与 3 个宽表时检查是否卡顿或反向弹跳。
4. **分栏模式测试**：在右栏打开本文件、左栏打开其他笔记，确认双栏布局无重叠、可独立滚动。
5. **侧边栏交互测试**：悬停云端未下载文件，确认仅显示分栏按钮且与云端图标无重叠。
6. **大纲跳转测试**：点击右侧大纲小圆点直达第 7 节与第 10 节，检查定位准确度。

---

## 9. 发布验收时间线（Mermaid Gantt）

```mermaid
gantt
    title Leafspan 1.5 性能验收计划
    dateFormat  YYYY-MM-DD
    section 切换优化
    移除主线程 lstat 与重复哈希       :done, a1, 2026-12-24, 1d
    快照缓存与 Live 宿主复用          :done, a2, 2026-12-25, 1d
    首屏渐进解析评估与压测            :active, a3, 2026-12-25, 1d
    section 端到端验收
    云端图标与分栏重叠回归            :done, b1, 2026-12-25, 1d
    长文档滚动与多图表水合验收        :b2, 2026-12-26, 1d
    XCTest 宿主机补跑与发布确认       :b3, 2026-12-26, 1d
```

---

## 10. 补充长表：常见渲染瓶颈排查矩阵

| 症状 | 常见根因 | 排查手段 | 修复方向 |
| --- | --- | --- | --- |
| 切换本地 `.md` 卡顿 | 主线程同步读文件 / `lstat` / 全文 `hashValue` | `sample` 抓主线程栈 | 移入 `Task.detached`，按 revision 缓存快照 |
| 滚到 Mermaid 区域卡死 | `WKWebView` 吞滚轮或每帧重绘 | 检查 `hitTest` / `scrollWheel` 透传 | 非交互态透传滚轮 + 缓存 SVG 高度 |
| 滚动条乱跳 | 图表异步展开改变 `LazyVStack` 总高 | 打开长文档快速拖动滚动条 | 预留上次渲染高度，或按行数估算占位 |
| 侧边栏按钮重叠 | 同一 `HStack` 内并列两个独立 `if` | 悬停未下载文件观察尾部槽位 | 合并为互斥 `if / else if` 固定宽度槽位 |
| 切回旧笔记仍慢 | 缓存上限过小或键包含易变字段 | 检查 `SnapshotStore` 命中率 | 提升 `maxEntries` 并按 `identity + hash` 命中 |
| 闲置 CPU 偏高 | `body` 频繁失效触发重排 / Accessibility 轮询 | `ps` 观察 CPU 趋势 | 减少无效 `@Published` 写入与重复计算 |

---

## 11. 结尾校验锚点

如果你看到这里，说明已经完整滚动或跳转到了长文档底部。建议顺便测试：

- 返回顶部按钮或 `Cmd+↑` 是否平滑；
- 切换深浅色主题时，4 张 Mermaid 图与 3 个表格的对比度是否清晰；
- 编辑模式下修改任意一行文字后切回阅读模式，是否仅重绘变动区块而非全篇闪烁。
