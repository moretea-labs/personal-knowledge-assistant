# Leafspan 主题开发规范（Format v2）

Leafspan 主题是**纯声明式 JSON 数据包**（`.leafspan-theme` 或 `.json`，最大 64 KB），不包含可执行代码，一套主题同时控制：
1. **Content 层（`colors`）**：正文画布、文字、代码块底色与链接色
2. **Chrome 层（`chrome`，可选）**：工作区二级顶栏底色、侧边栏/外框毛玻璃色温与强调色
3. **Syntax 层（`syntax`，可选）**：代码块语法高亮（关键字、字符串、注释、类型、数字、函数）
4. **排版与块样式（`typography` / `blocks`）**：字体风格、字号比例、行距、页宽、引用与代码块圆角

## 快速开始
最简单的方式：在 Leafspan **设置 → 外观与语言 → 社区主题** 中点击 **「导出当前主题模板 (.json)…」**，修改色值和 `id` / `name` 后再点击 **「导入主题…」** 即可实时预览与应用。

## 强校验规则（WCAG 可读性护栏）
- `formatVersion`：必须为 `2`
- `id`：仅支持小写字母、数字和连字符（正则 `^[a-z][a-z0-9-]{0,39}$`）
- 颜色格式：所有颜色均为 `{ "light": "#RRGGBB", "dark": "#RRGGBB" }` 双态色对
- 亮度与对比度：
  - `colors.canvas.light` 相对亮度 `> 0.60`，`colors.canvas.dark` 相对亮度 `< 0.25`
  - `canvas` 与 `ink`、`codeBackground` 与 `ink` 对比度均须 `≥ 4.5:1`
  - `canvas` 与 `link` 对比度须 `≥ 3.0:1`
- 标题阶梯：`heading1 > heading2 > heading3`

## JSON Schema 自动补全
在 VS Code / Cursor 中编写主题时，可在 JSON 顶部加入：
```json
"$schema": "./leafspan-theme.schema.json"
```
（导入前移除 `$schema` 键即可；Leafspan 仅接受规范内的顶层字段。）
