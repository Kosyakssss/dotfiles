---
name: pdf-to-markdown
description: Convert PDFs or images into clean, structured Markdown (preserving italics, headings, tables, LaTeX math, footnotes, and chart/figure descriptions) using lossless vector extraction for clean digital PDFs and local Apple Silicon MLX LightOnOCR-3-0.8B for scans, math-heavy papers, and complex layouts.
---

# PDF & Image to Markdown

Convert PDFs or document images to clean Markdown (including Obsidian clippings) locally on Apple Silicon with zero global installs (`uv run` handles dependencies automatically).

## How it routes

Run `${HOME}/.agents/skills/pdf-to-markdown/scripts/pdf2md.py` with `--mode auto` (the default):

1. **Inspects the document first**:
   - **Clean single-column born-digital prose PDFs** -> `extract` mode (lossless PyMuPDF vector+font extraction: preserves italics, bold, small caps, headings, section breaks, normalizes ligatures, strips running headers/footers, and resolves line-break hyphens using dictionary + document vocabulary). Fast (<1s) with zero OCR hallucination risk.
   - **Scanned PDFs, images, math-heavy papers, multi-column layouts, or figure-heavy PDFs** -> `ocr` mode (local Apple Silicon MLX VLM OCR using `lightonai/LightOnOCR-3-0.8B`, ~2.8 GB peak unified memory on 8GB M1, ~32 tok/s).

## Usage

Inspect a PDF to see detected fonts, image count, math signals, and recommended mode:

```bash
uv run --python 3.12 "$HOME/.agents/skills/pdf-to-markdown/scripts/pdf2md.py" --mode inspect input.pdf
```

Convert automatically (recommended):

```bash
uv run --python 3.12 "$HOME/.agents/skills/pdf-to-markdown/scripts/pdf2md.py" input.pdf -o output.md
```

Force local MLX OCR (transcription mode — clean Markdown + LaTeX `$...$`/`$$...$$` + tables):

```bash
uv run --python 3.12 "$HOME/.agents/skills/pdf-to-markdown/scripts/pdf2md.py" --mode ocr input.pdf -o output.md
```

Force grounding mode (adds layout block labels + bounding boxes, short figure descriptions, and chart data extracted as HTML tables):

```bash
uv run --python 3.12 "$HOME/.agents/skills/pdf-to-markdown/scripts/pdf2md.py" --mode grounding input.pdf -o output.md
```

Convert specific pages or an image:

```bash
uv run --python 3.12 "$HOME/.agents/skills/pdf-to-markdown/scripts/pdf2md.py" --mode ocr --pages 1-4,9 paper.pdf -o excerpt.md
uv run --python 3.12 "$HOME/.agents/skills/pdf-to-markdown/scripts/pdf2md.py" scan.png -o scan.md
```

Save directly as an Obsidian clipping (adds `urls:` frontmatter and `By: Author`):

```bash
uv run --python 3.12 "$HOME/.agents/skills/pdf-to-markdown/scripts/pdf2md.py" book.pdf \
  --clipping-author "Author Name" \
  -o "$HOME/Notes/Clippings/Title.md"
```

## Options

| Flag | Default | Purpose |
| --- | --- | --- |
| `--mode` | `auto` | `auto`, `inspect`, `extract`, `ocr`, or `grounding` |
| `--pages` | all | 1-based page list/ranges, e.g. `1-5,10` |
| `--model` | `lightonai/LightOnOCR-3-0.8B` | Any `mlx-vlm` OCR model (e.g. `mlx-community/LightOnOCR-2-1B-8bit`) |
| `--max-edge` | `1540` | Max rendered page edge in px (`2048` for tiny dense footnotes/tables; slower) |
| `--max-tokens` | `4096` | Max generated tokens per page |
| `--clipping-author` | none | Prepends Obsidian `urls:` frontmatter + `By: <author>` |
| `--clipping-url` | none | Optional URL under `urls:` frontmatter |

## Post-processing & verification

- For **long prose** (`extract` mode), check the output for footnotes, small-caps terms, and compound hyphenated words split across line breaks; fix any edge cases before moving into `${HOME}/Notes/Clippings/`.
- For **complex tables, charts, or diagrams** (`ocr` / `grounding` mode on 0.8B): the calling model MUST render the heavy pages as PNGs (via PyMuPDF) and visually verify/repair sparse merged-row tables, inset plot equations, and chart data tables against the actual page image rather than trusting 0.8B chart digits blindly. When exact figure fidelity matters (e.g. scientific plots), crop the figure using `--mode grounding` normalized `(x1,y1,x2,y2)` coordinates and embed it alongside the text. Increase `--max-edge 2048` if small subscripts or dense tables look cramped.
- For **Obsidian vault** additions, follow `${HOME}/Notes/My obsidian vault.md`: readable text goes in `${HOME}/Notes/Clippings/` with `urls:` frontmatter and `By: Author`, and link books/stories/papers from `${HOME}/Notes/Library/Books.md` or `${HOME}/Notes/Library/Papers.md`.
