---
name: pdf-to-markdown
description: Convert PDFs or images into clean, structured Markdown (preserving italics, headings, tables, LaTeX math, footnotes, and chart/figure descriptions) using lossless vector extraction for clean digital PDFs and local Apple Silicon MLX LightOnOCR-3-0.8B for scans, math-heavy papers, and complex layouts.
---

# PDF & Image to Markdown

Convert PDFs or images to clean Markdown locally on Apple Silicon via `uv run` (zero global installs).

## Routing (`--mode auto`, default)

`${HOME}/.agents/skills/pdf-to-markdown/scripts/pdf2md.py` inspects the file first:
- **Clean single-column born-digital prose** -> `extract` (lossless PyMuPDF vector+font extraction: italics, bold, small caps, headings, section breaks, ligatures, header/footer stripping, dictionary-backed de-hyphenation; <1s, zero hallucination).
- **Scans, images, math-heavy papers, multi-column or figure-heavy PDFs** -> `ocr` (local MLX `lightonai/LightOnOCR-3-0.8B`, ~2.8 GB peak RAM on 8GB M1, ~32 tok/s).

## Usage

```bash
PDF2MD="$HOME/.agents/skills/pdf-to-markdown/scripts/pdf2md.py"

uv run --python 3.12 "$PDF2MD" --mode inspect input.pdf               # inspect signals + recommended mode
uv run --python 3.12 "$PDF2MD" input.pdf -o output.md                 # auto-routed conversion
uv run --python 3.12 "$PDF2MD" --mode ocr --pages 1-4,9 paper.pdf -o out.md
uv run --python 3.12 "$PDF2MD" --mode grounding paper.pdf -o out.md   # layout boxes, figure descriptions, chart tables
uv run --python 3.12 "$PDF2MD" book.pdf --clipping-author "Author" -o "$HOME/Notes/Clippings/Title.md"
```

| Flag | Default | Purpose |
| --- | --- | --- |
| `--mode` | `auto` | `auto`, `inspect`, `extract`, `ocr`, or `grounding` |
| `--pages` | all | 1-based list/ranges, e.g. `1-5,10` |
| `--model` | `lightonai/LightOnOCR-3-0.8B` | Any `mlx-vlm` OCR model |
| `--max-edge` | `1540` | Max rendered page edge px (`2048` for tiny dense tables/footnotes) |
| `--max-tokens` | `4096` | Max generated tokens per page |
| `--clipping-author` / `--clipping-url` | none | Prepends Obsidian `urls:` frontmatter + `By: <author>` |

## Verification

- **Long prose (`extract`):** spot-check footnotes, small caps, and hyphenated compounds split across lines.
- **Heavy tables, charts, or diagrams (`ocr` / `grounding`):** render those pages to PNG via PyMuPDF and visually verify/fix sparse merged-row tables, inset plot equations, and chart digits rather than trusting 0.8B numbers blindly. For exact plots, crop using `--mode grounding` normalized `(x1,y1,x2,y2)` boxes and embed the image.
- **Obsidian vault:** follow `${HOME}/Notes/My obsidian vault.md` — readable text in `${HOME}/Notes/Clippings/` (`urls:` frontmatter + `By: Author`), linked from `${HOME}/Notes/Library/Books.md` or `Papers.md`.
