#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = [
#   "pymupdf>=1.25.0",
# ]
# ///
"""Hybrid PDF/image to Markdown converter.

- `inspect`: analyze a PDF and recommend `extract` vs `ocr`
- `extract`: fast, lossless font-aware Markdown extraction for clean born-digital prose PDFs
- `ocr`: delegate to local Apple Silicon MLX VLM OCR (`ocr_mlx.py`)
- `auto`: inspect first, then choose `extract` or `ocr`
"""

from __future__ import annotations

import argparse
import collections
import json
import re
import subprocess
import sys
from pathlib import Path

import pymupdf

IMAGE_EXTS = {".png", ".jpg", ".jpeg", ".webp", ".tiff", ".tif", ".bmp", ".heic"}
LIGATURES = {
    "\ufb00": "ff",
    "\ufb01": "fi",
    "\ufb02": "fl",
    "\ufb03": "ffi",
    "\ufb04": "ffl",
    "\ufb05": "ft",
    "\ufb06": "st",
}
SCAN_PRODUCERS = ("acrobat capture", "clearscan", "tesseract", "abbyy", "omnipage", "paperstream", "scannable", "camscanner")
MATH_FONT_HINTS = ("cmmi", "cmsy", "cmex", "msam", "msbm", "eufr", "stix", "cambria math", "latinmodern-math", "texgyre", "mt extra")


def clean_ligatures(text: str) -> str:
    for lig, rep in LIGATURES.items():
        text = text.replace(lig, rep)
    return text


def parse_pages(spec: str | None, total: int) -> list[int]:
    if not spec:
        return list(range(total))
    pages: list[int] = []
    seen: set[int] = set()
    for part in spec.split(","):
        part = part.strip()
        if not part:
            continue
        if "-" in part:
            a_s, b_s = part.split("-", 1)
            a = max(1, int(a_s))
            b = min(total, int(b_s))
            rng = range(a - 1, b)
        else:
            idx = int(part) - 1
            rng = [idx] if 0 <= idx < total else []
        for idx in rng:
            if idx not in seen:
                seen.add(idx)
                pages.append(idx)
    return pages


def inspect_pdf(pdf_path: Path) -> dict:
    doc = pymupdf.open(pdf_path)
    meta = doc.metadata or {}
    producer_blob = f"{meta.get('creator', '')} {meta.get('producer', '')}".lower()
    is_scan_producer = any(k in producer_blob for k in SCAN_PRODUCERS)

    total_pages = len(doc)
    sample_indices = list(range(min(total_pages, 12)))
    if total_pages > 12:
        step = max(1, total_pages // 8)
        sample_indices = sorted(set(sample_indices[:6] + list(range(0, total_pages, step))[:6] + [total_pages - 1]))

    total_chars = 0
    empty_pages = 0
    image_pages = 0
    total_images = 0
    math_font_hits = 0
    two_col_pages = 0
    fonts_counter: collections.Counter[str] = collections.Counter()

    for idx in sample_indices:
        page = doc[idx]
        text = page.get_text("text").strip()
        total_chars += len(text)
        if len(text) < 40:
            empty_pages += 1
        imgs = page.get_images(full=False)
        if imgs:
            image_pages += 1
            total_images += len(imgs)

        # Check fonts & multi-column geometry
        pw = page.rect.width
        left_blocks = 0
        right_blocks = 0
        for b in page.get_text("dict")["blocks"]:
            if b["type"] != 0:
                continue
            x0, y0, x1, y1 = b["bbox"]
            bw = x1 - x0
            if bw < pw * 0.48 and (y1 - y0) > 25:
                if x1 < pw * 0.55:
                    left_blocks += 1
                elif x0 > pw * 0.45:
                    right_blocks += 1
            for l in b["lines"]:
                for s in l["spans"]:
                    t = s["text"].strip()
                    if not t:
                        continue
                    fname = s["font"]
                    fonts_counter[fname] += len(t)
                    fl = fname.lower()
                    if any(h in fl for h in MATH_FONT_HINTS):
                        math_font_hits += len(t)
        if left_blocks >= 2 and right_blocks >= 2:
            two_col_pages += 1

    sampled = max(1, len(sample_indices))
    avg_chars = total_chars / sampled
    reasons: list[str] = []
    if is_scan_producer:
        reasons.append(f"scan producer ({meta.get('creator') or meta.get('producer')})")
    if empty_pages / sampled > 0.25 or avg_chars < 150:
        reasons.append(f"low/missing text layer (avg {avg_chars:.0f} chars/page, {empty_pages}/{sampled} near-empty)")
    if math_font_hits > 30:
        reasons.append(f"math fonts detected ({math_font_hits} chars)")
    if two_col_pages / sampled >= 0.3:
        reasons.append(f"multi-column layout ({two_col_pages}/{sampled} sampled pages)")
    if image_pages / sampled >= 0.4:
        reasons.append(f"heavy figures/images ({image_pages}/{sampled} sampled pages, {total_images} images)")

    recommended = "ocr" if reasons else "extract"
    return {
        "path": str(pdf_path),
        "pages": total_pages,
        "title": meta.get("title", ""),
        "author": meta.get("author", ""),
        "creator": meta.get("creator", ""),
        "producer": meta.get("producer", ""),
        "sampled_pages": sampled,
        "avg_chars_per_page": round(avg_chars, 1),
        "empty_sampled_pages": empty_pages,
        "image_sampled_pages": image_pages,
        "math_font_chars": math_font_hits,
        "two_col_sampled_pages": two_col_pages,
        "top_fonts": fonts_counter.most_common(6),
        "recommended_mode": recommended,
        "reasons": reasons or ["clean single-column born-digital text layer"],
    }


def load_dictionary() -> set[str]:
    words: set[str] = set()
    for p in (Path("/usr/share/dict/words"), Path("/usr/share/dict/web2")):
        if p.exists():
            for line in p.read_text(encoding="utf-8", errors="ignore").splitlines():
                words.add(line.strip().lower())
            break
    return words


def extract_prose_markdown(
    pdf_path: Path,
    page_indices: list[int],
    clipping_author: str | None = None,
    clipping_url: str | None = None,
) -> str:
    doc = pymupdf.open(pdf_path)
    dict_words = load_dictionary()

    # Build document vocabulary for accurate de-hyphenation
    raw_full = "\n".join(clean_ligatures(doc[i].get_text("text")) for i in page_indices)
    doc_words_plain = set(re.findall(r"\b[A-Za-z]{2,}\b", raw_full.lower()))
    doc_words_hyphen = set(re.findall(r"\b[A-Za-z]+-[A-Za-z]+\b", raw_full.lower()))

    def should_keep_hyphen(left: str, right: str) -> bool:
        l, r = left.lower(), right.lower()
        joined, hyph = l + r, f"{l}-{r}"
        if hyph in doc_words_hyphen and joined not in doc_words_plain:
            return True
        if joined in doc_words_plain or joined in dict_words:
            return False
        for suf in ("s", "es", "ed", "d", "ing", "er", "ers", "ly", "ness", "ment", "tion", "al", "ic", "ist", "ism", "ity"):
            if joined.endswith(suf) and len(joined) > len(suf) + 2:
                stem = joined[: -len(suf)]
                if stem in dict_words or (stem + "e") in dict_words or (stem.endswith("i") and stem[:-1] + "y" in dict_words):
                    return False
                if len(stem) >= 2 and stem[-1] == stem[-2] and stem[:-1] in dict_words:
                    return False
        if right and right[0].isupper():
            return True
        if l in {
            "self", "half", "all", "well", "ex", "mid", "anti", "non", "quasi", "pseudo",
            "pre", "so", "right", "left", "split", "two", "three", "four", "five", "six",
            "seven", "eight", "nine", "ten", "twenty", "thirty", "forty", "fifty", "sixty",
            "seventy", "eighty", "ninety", "first", "second", "third", "one", "fast", "slow",
            "fair", "high", "low", "full", "hard", "soft", "long", "short", "old", "new",
            "open", "cross", "wide", "deep", "color", "flip",
        }:
            return True
        if len(l) >= 3 and len(r) >= 3 and l in dict_words and r in dict_words:
            return True
        return False

    # Pass 1: gather visual lines per page & estimate body font size + running headers/footers
    size_counts: collections.Counter[float] = collections.Counter()
    top_lines: collections.Counter[str] = collections.Counter()
    bot_lines: collections.Counter[str] = collections.Counter()
    parsed_pages: list[tuple[float, float, list[list]]] = []

    for idx in page_indices:
        page = doc[idx]
        ph = page.rect.height
        d = page.get_text("dict")
        raw_lines = []
        for b in d["blocks"]:
            if b["type"] != 0:
                continue
            for l in b["lines"]:
                spans = [s for s in l["spans"] if s["text"].strip()]
                if not spans:
                    continue
                y0 = l["bbox"][1]
                x0 = l["bbox"][0]
                for s in spans:
                    size_counts[round(s["size"], 1)] += len(s["text"].strip())
                raw_lines.append((y0, x0, l["spans"]))
        raw_lines.sort(key=lambda r: (round(r[0], 1), round(r[1], 1)))
        merged = []
        for y0, x0, spans in raw_lines:
            if merged and abs(y0 - merged[-1][0]) < 3.0:
                merged[-1][2].extend(spans)
                merged[-1][1] = min(merged[-1][1], x0)
            else:
                merged.append([y0, x0, list(spans)])
        if merged:
            t_top = re.sub(r"\d+", "#", "".join(s["text"] for s in merged[0][2]).strip())
            t_bot = re.sub(r"\d+", "#", "".join(s["text"] for s in merged[-1][2]).strip())
            if merged[0][0] < ph * 0.12:
                top_lines[t_top] += 1
            if merged[-1][0] > ph * 0.88:
                bot_lines[t_bot] += 1
        parsed_pages.append((ph, page.rect.width, merged))

    body_size = size_counts.most_common(1)[0][0] if size_counts else 11.0
    min_repeat = max(2, len(page_indices) // 4)
    header_sigs = {k for k, v in top_lines.items() if v >= min_repeat or k == "#"}
    footer_sigs = {k for k, v in bot_lines.items() if v >= min_repeat or k == "#"}

    # Estimate typical line spacing & left margins per parity (recto/verso)
    dys: list[float] = []
    parity_x0: dict[int, collections.Counter[float]] = {0: collections.Counter(), 1: collections.Counter()}
    for p_i, (ph, _, merged) in enumerate(parsed_pages):
        ys = []
        for y0, x0, spans in merged:
            txt = "".join(s["text"] for s in spans).strip()
            sig = re.sub(r"\d+", "#", txt)
            if (y0 < ph * 0.12 and sig in header_sigs) or (y0 > ph * 0.88 and sig in footer_sigs):
                continue
            parity_x0[p_i % 2][round(x0, 1)] += 1
            ys.append(y0)
        for a, b in zip(ys, ys[1:]):
            dy = b - a
            if 6.0 < dy < body_size * 2.2:
                dys.append(dy)

    dys.sort()
    typical_dy = dys[len(dys) // 2] if dys else body_size * 1.35
    margin_by_parity = {
        k: (c.most_common(1)[0][0] if c else 0.0) for k, c in parity_x0.items()
    }

    def format_spans(spans: list[dict]) -> str:
        spans = sorted(spans, key=lambda s: s["bbox"][0])
        pieces = []
        for i, s in enumerate(spans):
            if i > 0:
                gap = s["bbox"][0] - spans[i - 1]["bbox"][2]
                if gap > 0.9 and not spans[i - 1]["text"].endswith(" ") and not s["text"].startswith(" "):
                    pieces.append({"text": " ", "font": "regular", "flags": 0})
            pieces.append(s)

        runs: list[list[str]] = []
        for s in pieces:
            txt = clean_ligatures(s["text"])
            if not txt:
                continue
            font = s.get("font", "")
            flags = s.get("flags", 0)
            is_italic = "Italic" in font or "Oblique" in font or bool(flags & 2)
            is_bold = ("Bold" in font or bool(flags & 16)) and "Semibold" not in font
            if "RegularSC" in font or "SmallCaps" in font:
                txt = txt.upper()
            style = "bolditalic" if (is_bold and is_italic) else "bold" if is_bold else "italic" if is_italic else "regular"
            if runs and runs[-1][0] == style:
                runs[-1][1] += txt
            else:
                runs.append([style, txt])

        out: list[str] = []
        for style, txt in runs:
            if style == "regular":
                out.append(txt)
            else:
                m = re.match(r"^(\s*)(.*?)(\s*)$", txt, re.S)
                assert m is not None
                pre, core, post = m.groups()
                if not core:
                    out.append(txt)
                else:
                    wrap = "***" if style == "bolditalic" else "**" if style == "bold" else "*"
                    out.append(f"{pre}{wrap}{core}{wrap}{post}")
        return "".join(out).replace("****", "").strip()

    def join_line(prev: str, nxt: str) -> str:
        m_prev = re.search(r"([A-Za-z]+)-(\*?)$", prev)
        m_nxt = re.match(r"^(\*?)([A-Za-z]+)", nxt)
        if m_prev and m_nxt and not prev.endswith("--") and not prev.endswith("—"):
            left, prev_star = m_prev.group(1), m_prev.group(2)
            nxt_star, right = m_nxt.group(1), m_nxt.group(2)
            keep = should_keep_hyphen(left, right)
            if keep:
                return (prev[:-1] + nxt[1:]) if (prev_star and nxt_star) else (prev + nxt)
            if prev_star and nxt_star:
                return prev[:-2] + nxt[1:]
            return prev[: m_prev.start(1)] + left + prev_star + nxt
        if prev.endswith("*") and nxt.startswith("*") and not prev.endswith("**"):
            return prev[:-1] + " " + nxt[1:]
        return prev + " " + nxt

    paragraphs: list[str] = []
    current_para: str | None = None

    for p_i, (ph, _, merged) in enumerate(parsed_pages):
        left_margin = margin_by_parity[p_i % 2]
        prev_y: float | None = None
        for y0, x0, spans in merged:
            raw_txt = "".join(s["text"] for s in spans).strip()
            sig = re.sub(r"\d+", "#", raw_txt)
            if (y0 < ph * 0.12 and sig in header_sigs) or (y0 > ph * 0.88 and sig in footer_sigs):
                continue
            sizes = [round(s["size"], 1) for s in spans if s["text"].strip()]
            max_sz = max(sizes) if sizes else body_size
            formatted = format_spans(spans)
            if not formatted:
                continue

            # Headings (clearly larger than body size, short standalone lines)
            if max_sz >= body_size + 2.5 and len(raw_txt) < 120:
                if current_para is not None:
                    paragraphs.append(current_para)
                    current_para = None
                level = "#" if (p_i == 0 and not paragraphs) else "##"
                paragraphs.append(f"{level} {formatted}")
                prev_y = y0
                continue

            if prev_y is not None and (y0 - prev_y) > typical_dy * 1.55:
                if current_para is not None:
                    paragraphs.append(current_para)
                    current_para = None
                if (y0 - prev_y) > typical_dy * 1.9:
                    paragraphs.append("---")

            is_indented = (x0 - left_margin) > 6.0
            if is_indented or current_para is None:
                if current_para is not None:
                    paragraphs.append(current_para)
                current_para = formatted
            else:
                current_para = join_line(current_para, formatted)
            prev_y = y0

    if current_para is not None:
        paragraphs.append(current_para)

    body = "\n\n".join(paragraphs)
    body = re.sub(r" {2,}", " ", body)

    if clipping_author is not None or clipping_url is not None:
        url_block = f"  - {clipping_url}\n" if clipping_url else ""
        author_line = f"By: {clipping_author}\n\n" if clipping_author else "\n"
        return f"---\nurls:\n{url_block}---\n{author_line}{body}\n"
    return body + "\n"


def main() -> int:
    ap = argparse.ArgumentParser(description="Convert PDF or image to Markdown (hybrid lossless extract + local MLX OCR).")
    ap.add_argument("input", type=Path, help="Input PDF or image file")
    ap.add_argument("-o", "--output", type=Path, help="Output .md path (defaults to stdout)")
    ap.add_argument("--mode", choices=("auto", "inspect", "extract", "ocr", "grounding"), default="auto")
    ap.add_argument("--pages", help="1-based page selection, e.g. '1-5,10'")
    ap.add_argument("--model", help="Override MLX OCR model ID")
    ap.add_argument("--max-edge", type=int, default=1540, help="Max rendered image edge in px for OCR (default 1540)")
    ap.add_argument("--max-tokens", type=int, default=4096, help="Max generated tokens per page for OCR")
    ap.add_argument("--clipping-author", help="Prepend Obsidian clipping frontmatter with By: AUTHOR")
    ap.add_argument("--clipping-url", help="Optional source URL for Obsidian clipping frontmatter")
    args = ap.parse_args()

    inp = args.input.expanduser().resolve()
    if not inp.exists():
        print(f"Error: file not found: {inp}", file=sys.stderr)
        return 1

    is_image = inp.suffix.lower() in IMAGE_EXTS
    if args.mode == "inspect":
        if is_image:
            print(json.dumps({"path": str(inp), "type": "image", "recommended_mode": "ocr"}, indent=2))
        else:
            print(json.dumps(inspect_pdf(inp), indent=2))
        return 0

    mode = args.mode
    if mode == "auto":
        if is_image:
            mode = "ocr"
        else:
            info = inspect_pdf(inp)
            mode = info["recommended_mode"]
            print(f"[pdf2md] auto -> {mode} ({'; '.join(info['reasons'])})", file=sys.stderr)

    if mode in ("ocr", "grounding"):
        ocr_script = Path(__file__).resolve().parent / "ocr_mlx.py"
        cmd = ["uv", "run", str(ocr_script), str(inp), "--max-edge", str(args.max_edge), "--max-tokens", str(args.max_tokens)]
        if mode == "grounding":
            cmd.append("--grounding")
        if args.pages:
            cmd.extend(["--pages", args.pages])
        if args.model:
            cmd.extend(["--model", args.model])
        if args.output:
            cmd.extend(["-o", str(args.output)])
        if args.clipping_author:
            cmd.extend(["--clipping-author", args.clipping_author])
        if args.clipping_url:
            cmd.extend(["--clipping-url", args.clipping_url])
        return subprocess.call(cmd)

    # Lossless prose extraction
    doc = pymupdf.open(inp)
    page_indices = parse_pages(args.pages, len(doc))
    md = extract_prose_markdown(inp, page_indices, args.clipping_author, args.clipping_url)
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(md, encoding="utf-8")
        print(f"[pdf2md] wrote {args.output} ({len(md)} chars, {len(page_indices)} pages)", file=sys.stderr)
    else:
        sys.stdout.write(md)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
