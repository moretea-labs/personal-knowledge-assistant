#!/usr/bin/env python3
"""Compose localized App Store promo screenshots for iPad 13" (2048x2732) and iPhone 6.7"/6.9" (1290x2796)."""

import argparse
from pathlib import Path
import sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageOps

DEVICE_PROFILES = {
    "ipad": {
        "portrait": (2048, 2732),
        "landscape": (2732, 2048),
        "raw_subdir": "raw6",
        "out_subdir": "final",
        "bezel": 30,
        "bezel_landscape": 26,
        "outer_radius": 68,
        "inner_radius": 64,
        "screen_radius": 38,
        "side_pad": 180,
        "text_pad": 220,
        "sub_pad": 260,
        "badge_size_en": 32,
        "badge_size_zh": 34,
        "title_size_en": 86,
        "title_size_zh": 92,
        "sub_size_en": 44,
        "sub_size_zh": 44,
        "pill_y": 108,
        "frame_min_top": 515,
        "bottom_margin": 92,
    },
    "iphone": {
        "portrait": (1290, 2796),
        "landscape": (2796, 1290),
        "raw_subdir": "raw-iphone",
        "out_subdir": "final-iphone",
        "bezel": 22,
        "bezel_landscape": 20,
        "outer_radius": 108,
        "inner_radius": 102,
        "screen_radius": 82,
        "side_pad": 130,
        "text_pad": 120,
        "sub_pad": 140,
        "badge_size_en": 26,
        "badge_size_zh": 28,
        "title_size_en": 66,
        "title_size_zh": 70,
        "sub_size_en": 34,
        "sub_size_zh": 36,
        "pill_y": 104,
        "frame_min_top": 490,
        "bottom_margin": 84,
    },
}
W, H = DEVICE_PROFILES["ipad"]["portrait"]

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


def compose_card(raw_path: Path, out_path: Path, spec: dict, is_zh: bool, device: str = "ipad"):
    profile = DEVICE_PROFILES[device]
    is_landscape = spec.get("orientation") == "landscape" and device == "ipad"
    cw, ch = profile["landscape"] if is_landscape else profile["portrait"]
    bg = make_gradient(cw, ch, spec["bg_top"], spec["bg_bot"], spec.get("glow"))
    canvas = bg.convert("RGBA")
    draw = ImageDraw.Draw(canvas)

    if is_zh:
        font_badge = load_font(FONT_PATHS_ZH_BOLD, 30 if is_landscape else profile["badge_size_zh"], index=2)
        font_title = load_font(FONT_PATHS_ZH_BOLD, 78 if is_landscape else profile["title_size_zh"], index=2)
        font_sub = load_font(FONT_PATHS_ZH_REG, 38 if is_landscape else profile["sub_size_zh"], index=0)
    else:
        font_badge = load_font(FONT_PATHS_EN_BOLD, 28 if is_landscape else profile["badge_size_en"], index=1)
        font_title = load_font(FONT_PATHS_EN_BOLD, 76 if is_landscape else profile["title_size_en"], index=1)
        font_sub = load_font(FONT_PATHS_EN_REG, 38 if is_landscape else profile["sub_size_en"], index=0)

    # Pill badge
    badge_text = spec["badge"]
    bb = draw.textbbox((0, 0), badge_text, font=font_badge)
    bw, bh = bb[2] - bb[0], bb[3] - bb[1]
    pill_pad_x = 48 if device == "iphone" else 60
    pill_w = bw + pill_pad_x
    pill_h = bh + (24 if is_landscape else (24 if device == "iphone" else 30))
    pill_x = (cw - pill_w) // 2
    pill_y = 62 if is_landscape else profile["pill_y"]
    draw.rounded_rectangle(
        [pill_x, pill_y, pill_x + pill_w, pill_y + pill_h],
        radius=pill_h // 2,
        fill=spec["badge_bg"],
        outline=spec["badge_border"],
        width=2,
    )
    draw.text(
        (pill_x + pill_pad_x // 2, pill_y + (pill_h - bh) // 2 - bb[1]),
        badge_text,
        font=font_badge,
        fill=spec["badge_fg"],
    )

    # Headline
    title_y = pill_y + pill_h + (28 if is_landscape else (36 if device == "iphone" else 44))
    title_lines = wrap_text(draw, spec["title"], font_title, cw - profile["text_pad"])
    cur_y = title_y
    for line in title_lines:
        tb = draw.textbbox((0, 0), line, font=font_title)
        tw, th = tb[2] - tb[0], tb[3] - tb[1]
        draw.text(((cw - tw) // 2, cur_y - tb[1]), line, font=font_title, fill=spec["title_fg"])
        cur_y += th + (16 if is_landscape else (18 if device == "iphone" else 24))

    # Subtitle
    cur_y += 8 if is_landscape else 12
    sub_lines = wrap_text(draw, spec["subtitle"], font_sub, cw - profile["sub_pad"])
    for line in sub_lines:
        sb = draw.textbbox((0, 0), line, font=font_sub)
        sw, sh = sb[2] - sb[0], sb[3] - sb[1]
        draw.text(((cw - sw) // 2, cur_y - sb[1]), line, font=font_sub, fill=spec["sub_fg"])
        cur_y += sh + (12 if is_landscape else (12 if device == "iphone" else 16))

    # Device frame placement
    screen_raw = ImageOps.exif_transpose(Image.open(raw_path)).convert("RGB")
    sw0, sh0 = screen_raw.size
    frame_top = max(cur_y + (36 if is_landscape else 48), 330 if is_landscape else profile["frame_min_top"])
    bottom_margin = 66 if is_landscape else profile["bottom_margin"]
    bezel = profile["bezel_landscape"] if is_landscape else profile["bezel"]
    max_screen_h = ch - frame_top - bottom_margin - bezel * 2
    max_screen_w = cw - profile["side_pad"] - bezel * 2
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
        radius=profile["inner_radius"] + 2,
        fill=(10, 20, 16, 95),
    )
    shadow = shadow.filter(ImageFilter.GaussianBlur(radius=46))
    canvas = Image.alpha_composite(canvas, shadow)

    # Outer metallic rim + dark device bezel
    fd = ImageDraw.Draw(canvas)
    fd.rounded_rectangle(
        [frame_x - 4, frame_y - 4, frame_x + frame_w + 4, frame_y + frame_h + 4],
        radius=profile["outer_radius"],
        fill=(110, 118, 114, 255) if not spec.get("dark") else (92, 102, 98, 255),
    )
    fd.rounded_rectangle(
        [frame_x, frame_y, frame_x + frame_w, frame_y + frame_h],
        radius=profile["inner_radius"],
        fill=(22, 24, 26, 255),
    )

    # Rounded mask for screen
    mask = Image.new("L", (target_sw, target_sh), 0)
    md = ImageDraw.Draw(mask)
    md.rounded_rectangle([0, 0, target_sw, target_sh], radius=profile["screen_radius"], fill=255)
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
        ("03_pdf_study_split.png", "01_pdf_study_split.png", {
            **LIGHT_SKY,
            "badge": "PDF READING & NOTES",
            "title": "Read PDFs & Take Notes Side by Side",
            "subtitle": "Highlight key passages and jot ideas right next to the page",
        }),
        ("05_editable_mind_maps_pro.png", "02_editable_mind_maps.png", {
            **LIGHT_PAPER,
            "badge": "EDITABLE MIND MAPS",
            "title": "Turn Notes Into Clear Mind Maps",
            "subtitle": "See the big picture at a glance and drag ideas into place",
        }),
        ("04_apple_pencil_handwritten.png", "03_apple_pencil_notes.png", {
            **LIGHT_WARM,
            "badge": "APPLE PENCIL & SKETCH",
            "title": "Handwrite & Sketch Just Like Paper",
            "subtitle": "Jot freely on paged paper and sketch clean diagrams anytime",
        }),
        ("01_library_workspace.png", "04_clean_notes_library.png", {
            **LIGHT_WARM,
            "badge": "CLEAN NOTES & SEARCH",
            "title": "Write Clearly, Find Anything Fast",
            "subtitle": "Keep drafts organized on your iPad, offline with no account",
        }),
        ("02_markdown_editorial_reader.png", "05_effortless_formatting.png", {
            **LIGHT_PAPER,
            "badge": "LIVE MARKDOWN & DIAGRAMS",
            "title": "Write Live Markdown With Math & Charts",
            "subtitle": "Clean instant layout with callouts, tables, LaTeX, and Mermaid",
        }),
    ],
    "zh-Hans": [
        ("03_pdf_study_split.png", "01_pdf_study_split.png", {
            **LIGHT_SKY,
            "badge": "PDF 阅读与批注",
            "title": "边读 PDF 边记笔记，重点随手收",
            "subtitle": "看论文、读资料划重点，摘录自动附带可跳回页码",
        }),
        ("05_editable_mind_maps_pro.png", "02_editable_mind_maps.png", {
            **LIGHT_PAPER,
            "badge": "可编辑思维导图",
            "title": "笔记一键变导图，思路瞬间理清",
            "subtitle": "写完大纲自动生成导图，拖拽节点就能重排想法",
        }),
        ("04_apple_pencil_handwritten.png", "03_apple_pencil_notes.png", {
            **LIGHT_WARM,
            "badge": "APPLE PENCIL 手写",
            "title": "提笔手写圈画，像在纸上一样自然",
            "subtitle": "多页纸张随心涂画，顺手画出流程框图理清方案",
        }),
        ("01_library_workspace.png", "04_clean_notes_library.png", {
            **LIGHT_WARM,
            "badge": "离线笔记 · 语音闪记",
            "title": "清爽记笔记，语音与搜索一秒直达",
            "subtitle": "本地留存免账号，随时语音速记、桌面小组件随手记",
        }),
        ("02_markdown_editorial_reader.png", "05_effortless_formatting.png", {
            **LIGHT_PAPER,
            "badge": "所见即所得 · 公式与图表",
            "title": "所见即所得写作，公式图表自动美排",
            "subtitle": "边写边看成品排版，提示框、表格、LaTeX 与 Mermaid 一气呵成",
        }),
    ],
}

def main():
    parser = argparse.ArgumentParser(description="Compose App Store promo screenshots for iPad or iPhone.")
    parser.add_argument("--device", choices=sorted(DEVICE_PROFILES.keys()), default="ipad")
    parser.add_argument("--raw-dir", type=Path, default=None, help="Override raw screenshots root directory")
    parser.add_argument("--out-dir", type=Path, default=None, help="Override composed screenshots output directory")
    args = parser.parse_args()

    profile = DEVICE_PROFILES[args.device]
    root = Path("integrations/pks-notes-ipad/.build/appstore/screenshots")
    raw_base = args.raw_dir or (root / profile["raw_subdir"])
    final_base = args.out_dir or (root / profile["out_subdir"])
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
            compose_card(raw_path, out_dir / out_name, spec, is_zh=locale.startswith("zh"), device=args.device)


if __name__ == "__main__":
    main()
