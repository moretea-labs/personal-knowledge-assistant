#!/usr/bin/env python3
"""Compose 6 localized 2048x2732 (13-inch iPad Pro) App Store promo screenshots per locale."""

from pathlib import Path
import sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageOps

W, H = 2048, 2732

FONT_PATHS_EN_BOLD = [
    "/System/Library/Fonts/HelveticaNeue.ttc",
    "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
]
FONT_PATHS_EN_REG = [
    "/System/Library/Fonts/HelveticaNeue.ttc",
    "/System/Library/Fonts/Supplemental/Arial.ttf",
]
FONT_PATHS_ZH_BOLD = [
    "/System/Library/Fonts/Hiragino Sans GB.ttc",
    "/System/Library/Fonts/STHeiti Medium.ttc",
]
FONT_PATHS_ZH_REG = [
    "/System/Library/Fonts/Hiragino Sans GB.ttc",
    "/System/Library/Fonts/STHeiti Light.ttc",
]


def load_font(candidates, size, index=0):
    for p in candidates:
        if Path(p).exists():
            try:
                return ImageFont.truetype(p, size=size, index=index)
            except Exception:
                try:
                    return ImageFont.truetype(p, size=size)
                except Exception:
                    continue
    return ImageFont.load_default()


def make_gradient(w, h, top_rgb, bot_rgb, glow_rgb=None):
    img = Image.new("RGB", (w, h), top_rgb)
    draw = ImageDraw.Draw(img)
    for y in range(h):
        t = y / (h - 1)
        r = int(top_rgb[0] + (bot_rgb[0] - top_rgb[0]) * t)
        g = int(top_rgb[1] + (bot_rgb[1] - top_rgb[1]) * t)
        b = int(top_rgb[2] + (bot_rgb[2] - top_rgb[2]) * t)
        draw.line([(0, y), (w, y)], fill=(r, g, b))
    if glow_rgb:
        overlay = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        od = ImageDraw.Draw(overlay)
        cx, cy = w // 2, int(h * 0.56)
        od.ellipse([cx - 880, cy - 880, cx + 880, cy + 880], fill=(*glow_rgb, 48))
        overlay = overlay.filter(ImageFilter.GaussianBlur(radius=180))
        img = Image.alpha_composite(img.convert("RGBA"), overlay).convert("RGB")
    return img


def wrap_text(draw, text, font, max_w):
    if "\n" in text:
        out = []
        for part in text.split("\n"):
            out.extend(wrap_text(draw, part, font, max_w))
        return out
    if " " in text and not any("\u4e00" <= ch <= "\u9fff" for ch in text):
        words = text.split(" ")
        lines, cur = [], ""
        for w in words:
            cand = (cur + " " + w).strip()
            if draw.textbbox((0, 0), cand, font=font)[2] <= max_w or not cur:
                cur = cand
            else:
                lines.append(cur)
                cur = w
        if cur:
            lines.append(cur)
        return lines
    lines, cur = [], ""
    for ch in text:
        cand = cur + ch
        if draw.textbbox((0, 0), cand, font=font)[2] <= max_w or not cur:
            cur = cand
        else:
            lines.append(cur)
            cur = ch
    if cur:
        lines.append(cur)
    return lines


def compose_card(raw_path: Path, out_path: Path, spec: dict, is_zh: bool):
    is_landscape = spec.get("orientation") == "landscape"
    cw, ch = (2732, 2048) if is_landscape else (W, H)
    bg = make_gradient(cw, ch, spec["bg_top"], spec["bg_bot"], spec.get("glow"))
    canvas = bg.convert("RGBA")
    draw = ImageDraw.Draw(canvas)

    if is_zh:
        font_badge = load_font(FONT_PATHS_ZH_BOLD, 30 if is_landscape else 34, index=2)
        font_title = load_font(FONT_PATHS_ZH_BOLD, 78 if is_landscape else 92, index=2)
        font_sub = load_font(FONT_PATHS_ZH_REG, 38 if is_landscape else 44, index=0)
    else:
        font_badge = load_font(FONT_PATHS_EN_BOLD, 28 if is_landscape else 32, index=1)
        font_title = load_font(FONT_PATHS_EN_BOLD, 76 if is_landscape else 86, index=1)
        font_sub = load_font(FONT_PATHS_EN_REG, 38 if is_landscape else 44, index=0)

    # Pill badge
    badge_text = spec["badge"]
    bb = draw.textbbox((0, 0), badge_text, font=font_badge)
    bw, bh = bb[2] - bb[0], bb[3] - bb[1]
    pill_w = bw + 60
    pill_h = bh + (24 if is_landscape else 30)
    pill_x = (cw - pill_w) // 2
    pill_y = 62 if is_landscape else 108
    draw.rounded_rectangle(
        [pill_x, pill_y, pill_x + pill_w, pill_y + pill_h],
        radius=pill_h // 2,
        fill=spec["badge_bg"],
        outline=spec["badge_border"],
        width=2,
    )
    draw.text(
        (pill_x + 30, pill_y + (pill_h - bh) // 2 - bb[1]),
        badge_text,
        font=font_badge,
        fill=spec["badge_fg"],
    )

    # Headline
    title_y = pill_y + pill_h + (28 if is_landscape else 44)
    title_lines = wrap_text(draw, spec["title"], font_title, cw - 220)
    cur_y = title_y
    for line in title_lines:
        tb = draw.textbbox((0, 0), line, font=font_title)
        tw, th = tb[2] - tb[0], tb[3] - tb[1]
        draw.text(((cw - tw) // 2, cur_y - tb[1]), line, font=font_title, fill=spec["title_fg"])
        cur_y += th + (16 if is_landscape else 24)

    # Subtitle
    cur_y += 8 if is_landscape else 12
    sub_lines = wrap_text(draw, spec["subtitle"], font_sub, cw - 260)
    for line in sub_lines:
        sb = draw.textbbox((0, 0), line, font=font_sub)
        sw, sh = sb[2] - sb[0], sb[3] - sb[1]
        draw.text(((cw - sw) // 2, cur_y - sb[1]), line, font=font_sub, fill=spec["sub_fg"])
        cur_y += sh + (12 if is_landscape else 16)

    # Device frame placement
    screen_raw = ImageOps.exif_transpose(Image.open(raw_path)).convert("RGB")
    sw0, sh0 = screen_raw.size
    frame_top = max(cur_y + (36 if is_landscape else 56), 330 if is_landscape else 515)
    bottom_margin = 66 if is_landscape else 92
    bezel = 26 if is_landscape else 30
    max_screen_h = ch - frame_top - bottom_margin - bezel * 2
    max_screen_w = cw - 180 - bezel * 2
    scale = min(max_screen_w / sw0, max_screen_h / sh0)
    target_sw = int(round(sw0 * scale))
    target_sh = int(round(sh0 * scale))

    screen_resized = screen_raw.resize((target_sw, target_sh), Image.Resampling.LANCZOS)

    frame_w = target_sw + bezel * 2
    frame_h = target_sh + bezel * 2
    frame_x = (cw - frame_w) // 2
    frame_y = frame_top + (max_screen_h - target_sh) // 2

    # Drop shadow
    shadow = Image.new("RGBA", (cw, ch), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.rounded_rectangle(
        [frame_x + 8, frame_y + 28, frame_x + frame_w + 8, frame_y + frame_h + 28],
        radius=66,
        fill=(10, 20, 16, 95),
    )
    shadow = shadow.filter(ImageFilter.GaussianBlur(radius=46))
    canvas = Image.alpha_composite(canvas, shadow)

    # Outer metallic rim + dark iPad Pro bezel
    fd = ImageDraw.Draw(canvas)
    fd.rounded_rectangle(
        [frame_x - 4, frame_y - 4, frame_x + frame_w + 4, frame_y + frame_h + 4],
        radius=68,
        fill=(110, 118, 114, 255) if not spec.get("dark") else (92, 102, 98, 255),
    )
    fd.rounded_rectangle(
        [frame_x, frame_y, frame_x + frame_w, frame_y + frame_h],
        radius=64,
        fill=(22, 24, 26, 255),
    )

    # Rounded mask for screen
    mask = Image.new("L", (target_sw, target_sh), 0)
    md = ImageDraw.Draw(mask)
    md.rounded_rectangle([0, 0, target_sw, target_sh], radius=38, fill=255)
    canvas.paste(screen_resized.convert("RGBA"), (frame_x + bezel, frame_y + bezel), mask)

    out_path.parent.mkdir(parents=True, exist_ok=True)
    canvas.convert("RGB").save(out_path, format="PNG", optimize=True)
    print(f"WROTE {out_path} ({cw}x{ch} RGB, {out_path.stat().st_size // 1024}K)")


LIGHT_WARM = {
    "bg_top": (246, 249, 245),
    "bg_bot": (229, 239, 231),
    "glow": (122, 188, 148),
    "badge_bg": (223, 241, 230, 255),
    "badge_border": (168, 212, 186, 255),
    "badge_fg": (25, 92, 60, 255),
    "title_fg": (20, 32, 26, 255),
    "sub_fg": (76, 94, 84, 255),
    "dark": False,
}

LIGHT_PAPER = {
    "bg_top": (250, 248, 242),
    "bg_bot": (236, 232, 221),
    "glow": (196, 176, 134),
    "badge_bg": (242, 236, 222, 255),
    "badge_border": (214, 200, 172, 255),
    "badge_fg": (102, 74, 34, 255),
    "title_fg": (28, 26, 22, 255),
    "sub_fg": (94, 88, 78, 255),
    "dark": False,
}

LIGHT_SKY = {
    "bg_top": (244, 248, 252),
    "bg_bot": (226, 236, 246),
    "glow": (128, 168, 212),
    "badge_bg": (222, 235, 248, 255),
    "badge_border": (176, 204, 232, 255),
    "badge_fg": (28, 78, 128, 255),
    "title_fg": (20, 30, 42, 255),
    "sub_fg": (76, 92, 110, 255),
    "dark": False,
}

DARK_FOREST = {
    "bg_top": (18, 26, 23),
    "bg_bot": (10, 15, 13),
    "glow": (42, 120, 84),
    "badge_bg": (26, 54, 42, 255),
    "badge_border": (56, 114, 88, 255),
    "badge_fg": (146, 232, 188, 255),
    "title_fg": (244, 249, 246, 255),
    "sub_fg": (176, 194, 184, 255),
    "dark": True,
}

SPECS = {
    "en-US": [
        ("01_library_workspace.png", "01_local_markdown_workspace.png", {
            **LIGHT_WARM,
            "badge": "LOCAL-FIRST · ONE-TIME PURCHASE",
            "title": "Local Markdown Notes, Yours Forever",
            "subtitle": "Keep .md notes & PDFs offline in local folders with iCloud sync and zero subscriptions.",
        }),
        ("03_pdf_study_split.png", "02_pdf_study_split.png", {
            **LIGHT_SKY,
            "badge": "PDF NOTES & MARKUP",
            "title": "Read & Markup PDFs in Split View",
            "subtitle": "Highlight passages, sketch with Apple Pencil ink, and cite into linked Markdown notes.",
        }),
        ("05_editable_mind_maps_pro.png", "03_editable_mind_maps_pro.png", {
            **LIGHT_PAPER,
            "badge": "EDITABLE MIND MAPS · LEAFSPAN PRO",
            "title": "Editable Mind Maps, Synced with Markdown",
            "subtitle": "Brainstorm visually and restructure branches directly from the same local .md file.",
        }),
        ("02_markdown_editorial_reader.png", "04_markdown_editorial_reader.png", {
            **LIGHT_PAPER,
            "badge": "EDITORIAL MARKDOWN",
            "title": "Rich Markdown, Math & Mermaid",
            "subtitle": "Clean reading typography with live Mermaid diagrams, KaTeX equations, and outlines.",
        }),
        ("04_apple_pencil_handwritten.png", "05_apple_pencil_handwritten.png", {
            **LIGHT_WARM,
            "badge": "APPLE PENCIL & DIAGRAMS",
            "title": "Sketch Freely on Paged Paper",
            "subtitle": "Combine PencilKit handwriting with structured flowchart shapes in portable .leafnote files.",
        }),
        ("06_quick_open_dark_mode.png", "06_quick_open_dark_mode.png", {
            **DARK_FOREST,
            "badge": "REFINED DARK MODE · OFFLINE",
            "title": "Calm Focus, Day or Night",
            "subtitle": "A refined dark workspace for late-night reading—no account, no cloud lock-in, works offline.",
        }),
        ("07_landscape_split_studio.png", "07_landscape_split_studio.png", {
            **LIGHT_SKY,
            "orientation": "landscape",
            "badge": "LANDSCAPE SPLIT STUDIO",
            "title": "Write & Preview Side by Side",
            "subtitle": "Full-width iPad landscape split view—edit Markdown on the left, see live Mermaid & math on the right.",
        }),
    ],
    "zh-Hans": [
        ("01_library_workspace.png", "01_local_markdown_workspace.png", {
            **LIGHT_WARM,
            "badge": "本地优先 · 一次买断无订阅",
            "title": "本地 Markdown 笔记，买断制无订阅",
            "subtitle": "纯文本 .md 与 PDF 离线存于本地文件夹，支持 iCloud 同步，笔记完全归你所有",
        }),
        ("03_pdf_study_split.png", "02_pdf_study_split.png", {
            **LIGHT_SKY,
            "badge": "PDF 批注与阅读笔记",
            "title": "PDF 精读与批注，划词即刻记笔记",
            "subtitle": "支持全文检索、重点高亮与 Apple Pencil 墨迹标注，边读论文边写关联 Markdown 笔记",
        }),
        ("05_editable_mind_maps_pro.png", "03_editable_mind_maps_pro.png", {
            **LIGHT_PAPER,
            "badge": "可编辑思维导图 · LEAFSPAN PRO",
            "title": "可编辑思维导图，Markdown 双向同步",
            "subtitle": "大纲与思维导图共用同一份本地 .md 文件，可视化发散与结构化写作实时联动",
        }),
        ("02_markdown_editorial_reader.png", "04_markdown_editorial_reader.png", {
            **LIGHT_PAPER,
            "badge": "出版级 MARKDOWN 阅读与写作",
            "title": "富文本排版、图表与数学公式",
            "subtitle": "原生渲染 Mermaid 流程图、KaTeX 数学公式与代码块，专注沉浸阅读",
        }),
        ("04_apple_pencil_handwritten.png", "05_apple_pencil_handwritten.png", {
            **LIGHT_WARM,
            "badge": "APPLE PENCIL 手写与流程图",
            "title": "自由墨迹，结合结构化流程图",
            "subtitle": "在 .leafnote 多页画布中畅快书写，一键插入节点与连线梳理思路",
        }),
        ("06_quick_open_dark_mode.png", "06_quick_open_dark_mode.png", {
            **DARK_FOREST,
            "badge": "护眼深色模式 · 纯离线",
            "title": "昼夜专注，沉浸本地知识库",
            "subtitle": "精致暗色主题护眼舒适，零账号、无云端锁定，纯离线随时安心创作",
        }),
        ("07_landscape_split_studio.png", "07_landscape_split_studio.png", {
            **LIGHT_SKY,
            "orientation": "landscape",
            "badge": "横屏双栏分屏工作室",
            "title": "横屏分屏，边写边看实时预览",
            "subtitle": "充分释放 iPad 横屏大视野，左侧专注编写 Markdown，右侧实时渲染图表与数学公式",
        }),
    ],
}

def main():
    root = Path("integrations/pks-notes-ipad/.build/appstore/screenshots")
    raw_base = root / "raw6"
    final_base = root / "final"
    for locale, items in SPECS.items():
        # Clear stale files in final/<locale>
        out_dir = final_base / locale
        out_dir.mkdir(parents=True, exist_ok=True)
        for old in out_dir.glob("*.png"):
            old.unlink()
        for raw_name, out_name, spec in items:
            raw_path = raw_base / locale / raw_name
            if not raw_path.exists():
                print(f"ERROR: missing {raw_path}", file=sys.stderr)
                sys.exit(1)
            compose_card(raw_path, out_dir / out_name, spec, is_zh=locale.startswith("zh"))


if __name__ == "__main__":
    main()
