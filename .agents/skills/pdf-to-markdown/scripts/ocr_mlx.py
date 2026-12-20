#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = [
#   "mlx-vlm>=0.8.0",
#   "pymupdf>=1.25.0",
#   "pillow>=10.3.0",
# ]
# ///
"""Local Apple Silicon MLX VLM OCR (LightOnOCR) for PDFs and images -> Markdown."""

from __future__ import annotations

import argparse
import gc
import os
import re
import sys
import tempfile
import time
from pathlib import Path

import mlx.core as mx
import pymupdf
from mlx_vlm import generate, load
from mlx_vlm.prompt_utils import apply_chat_template
from mlx_vlm.utils import load_config
from PIL import Image

DEFAULT_MODEL = "lightonai/LightOnOCR-3-0.8B"
IMAGE_EXTS = {".png", ".jpg", ".jpeg", ".webp", ".tiff", ".tif", ".bmp", ".heic"}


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
            rng = range(max(1, int(a_s)) - 1, min(total, int(b_s)))
        else:
            idx = int(part) - 1
            rng = [idx] if 0 <= idx < total else []
        for idx in rng:
            if idx not in seen:
                seen.add(idx)
                pages.append(idx)
    return pages


def render_page_png(page: pymupdf.Page, max_edge: int, out_path: Path) -> tuple[int, int]:
    rect = page.rect
    longest = max(rect.width, rect.height)
    scale = max_edge / longest if longest > 0 else 2.0
    pix = page.get_pixmap(matrix=pymupdf.Matrix(scale, scale), alpha=False)
    pix.save(str(out_path))
    return pix.width, pix.height


def resize_image_if_needed(src: Path, max_edge: int, out_path: Path) -> tuple[int, int]:
    with Image.open(src) as im:
        im = im.convert("RGB")
        w, h = im.size
        longest = max(w, h)
        if longest > max_edge:
            ratio = max_edge / longest
            im = im.resize((int(w * ratio), int(h * ratio)), Image.Resampling.LANCZOS)
        im.save(out_path, format="PNG")
        return im.size


def clean_page_output(text: str) -> str:
    text = text.strip()
    # Strip trailing special tokens if any leak through
    text = re.sub(r"<\|im_end\|>.*$", "", text, flags=re.S).strip()
    return text


def main() -> int:
    ap = argparse.ArgumentParser(description="Run local Apple Silicon MLX LightOnOCR on PDFs or images.")
    ap.add_argument("input", type=Path, help="Input PDF or image file")
    ap.add_argument("-o", "--output", type=Path, help="Output .md path (defaults to stdout)")
    ap.add_argument("--model", default=DEFAULT_MODEL, help=f"HF model ID (default: {DEFAULT_MODEL})")
    ap.add_argument("--pages", help="1-based page selection, e.g. '1-3,7'")
    ap.add_argument("--max-edge", type=int, default=1540, help="Max rendered image edge in px (default: 1540)")
    ap.add_argument("--max-tokens", type=int, default=4096, help="Max tokens per page (default: 4096)")
    ap.add_argument("--temperature", type=float, default=0.0, help="Sampling temperature (default: 0.0)")
    ap.add_argument("--grounding", action="store_true", help="Use LightOnOCR-3 grounding prompt (layout tags + chart tables + image descriptions)")
    ap.add_argument("--page-breaks", action="store_true", help="Insert <!-- page N --> comments between pages")
    ap.add_argument("--clipping-author", help="Prepend Obsidian clipping frontmatter with By: AUTHOR")
    ap.add_argument("--clipping-url", help="Optional source URL for Obsidian clipping frontmatter")
    args = ap.parse_args()

    inp = args.input.expanduser().resolve()
    if not inp.exists():
        print(f"Error: file not found: {inp}", file=sys.stderr)
        return 1

    t0 = time.perf_counter()
    print(f"[ocr_mlx] loading {args.model}...", file=sys.stderr)
    model, processor = load(args.model)
    config = load_config(args.model)
    load_s = time.perf_counter() - t0
    print(f"[ocr_mlx] loaded in {load_s:.1f}s (peak mem: {mx.get_peak_memory()/1e9:.2f} GB)", file=sys.stderr)

    prompt = "grounding" if args.grounding else ""
    try:
        formatted_prompt = apply_chat_template(processor, config, prompt, num_images=1, enable_thinking=False)
    except TypeError:
        formatted_prompt = apply_chat_template(processor, config, prompt, num_images=1)

    outputs: list[str] = []
    with tempfile.TemporaryDirectory(prefix="pdf2md_ocr_") as tmp:
        tmp_dir = Path(tmp)
        is_image = inp.suffix.lower() in IMAGE_EXTS
        if is_image:
            img_path = tmp_dir / "page_1.png"
            w, h = resize_image_if_needed(inp, args.max_edge, img_path)
            tasks = [(1, img_path, w, h)]
        else:
            doc = pymupdf.open(inp)
            page_indices = parse_pages(args.pages, len(doc))
            tasks = []
            for idx in page_indices:
                img_path = tmp_dir / f"page_{idx + 1}.png"
                w, h = render_page_png(doc[idx], args.max_edge, img_path)
                tasks.append((idx + 1, img_path, w, h))

        for i, (page_no, img_path, w, h) in enumerate(tasks, 1):
            mx.reset_peak_memory()
            pt0 = time.perf_counter()
            res = generate(
                model,
                processor,
                formatted_prompt,
                image=[str(img_path)],
                max_tokens=args.max_tokens,
                temperature=args.temperature,
                verbose=False,
            )
            dt = time.perf_counter() - pt0
            text = clean_page_output(res.text if hasattr(res, "text") else str(res))
            peak_gb = mx.get_peak_memory() / 1e9
            tok_s = getattr(res, "generation_tps", 0.0)
            gen_toks = getattr(res, "generation_tokens", 0)
            print(
                f"[ocr_mlx] page {page_no} ({i}/{len(tasks)}, {w}x{h}): "
                f"{dt:.1f}s, {gen_toks} tok ({tok_s:.1f} tok/s), peak {peak_gb:.2f} GB",
                file=sys.stderr,
            )
            if args.page_breaks:
                outputs.append(f"<!-- page {page_no} -->\n\n{text}")
            else:
                outputs.append(text)
            mx.clear_cache()
            gc.collect()

    body = "\n\n".join(outputs).strip()
    if args.clipping_author is not None or args.clipping_url is not None:
        url_block = f"  - {args.clipping_url}\n" if args.clipping_url else ""
        author_line = f"By: {args.clipping_author}\n\n" if args.clipping_author else "\n"
        final_md = f"---\nurls:\n{url_block}---\n{author_line}{body}\n"
    else:
        final_md = body + "\n"

    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(final_md, encoding="utf-8")
        print(f"[ocr_mlx] wrote {args.output} ({len(final_md)} chars)", file=sys.stderr)
    else:
        sys.stdout.write(final_md)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
