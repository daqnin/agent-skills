#!/usr/bin/env python3
"""Combine single-page itinerary PDFs into centered A4 print sheets."""

from __future__ import annotations

import argparse
import math
import re
import shutil
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable

try:
    from PIL import Image
    from pypdf import PdfReader
    from reportlab.lib.pagesizes import A4, landscape
    from reportlab.lib.utils import ImageReader
    from reportlab.pdfgen import canvas
except ImportError as exc:
    raise SystemExit(
        f"Missing Python dependency: {exc.name}. "
        "Install pypdf, reportlab, and Pillow in the active Python environment."
    ) from exc


DATETIME_RE = re.compile(
    r"(20\d{2})[-/.](\d{1,2})[-/.](\d{1,2})"
    r"[ T]+(\d{1,2}):(\d{2})"
)


@dataclass(frozen=True)
class SourcePdf:
    path: Path
    sort_key: tuple[object, ...]


@dataclass(frozen=True)
class PreparedPdf:
    source: SourcePdf
    image_path: Path
    crop_box: tuple[int, int, int, int]


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description=(
            "Crop single-page itinerary PDFs and place up to four centered items "
            "on each A4 landscape page."
        ),
        formatter_class=argparse.ArgumentDefaultsHelpFormatter,
    )
    parser.add_argument("input_dir", type=Path, help="Directory containing itinerary PDFs")
    parser.add_argument(
        "-o",
        "--output",
        type=Path,
        help="Output PDF path; defaults beside the input directory",
    )
    parser.add_argument(
        "--recursive",
        action="store_true",
        help="Scan subdirectories recursively",
    )
    parser.add_argument(
        "--exclude-dir",
        action="append",
        default=["fp"],
        help="Directory name to skip during recursive scans; may be repeated",
    )
    parser.add_argument(
        "--sort",
        choices=("date", "name"),
        default="date",
        help="Sort by earliest extracted date-time or by filename",
    )
    parser.add_argument(
        "--dpi",
        type=int,
        default=400,
        help="Rasterization resolution for source pages",
    )
    parser.add_argument(
        "--margin-pt",
        type=float,
        default=8.0,
        help="Whitespace kept around the detected content",
    )
    parser.add_argument(
        "--cell-padding-pt",
        type=float,
        default=6.0,
        help="Padding inside each quarter-page cell",
    )
    parser.add_argument(
        "--title",
        default="Itinerary PDF Sheet",
        help="PDF metadata title",
    )
    parser.add_argument(
        "--pdftoppm",
        help="Path to Poppler pdftoppm; otherwise use PATH",
    )
    return parser.parse_args()


def normalize_datetime_match(match: tuple[str, ...]) -> tuple[int, ...]:
    year, month, day, hour, minute = (int(part) for part in match)
    return year, month, day, hour, minute


def read_pdf_sort_key(pdf_path: Path, sort_mode: str) -> tuple[object, ...]:
    if sort_mode == "name":
        return 0, pdf_path.name.casefold()

    reader = PdfReader(str(pdf_path))
    if len(reader.pages) != 1:
        raise ValueError(
            f"{pdf_path.name}: expected exactly one page, found {len(reader.pages)}"
        )
    text = reader.pages[0].extract_text() or ""
    matches = DATETIME_RE.findall(text)
    if not matches:
        return 1, pdf_path.name.casefold()
    return 0, min(normalize_datetime_match(match) for match in matches)


def discover_pdfs(
    input_dir: Path,
    output: Path,
    recursive: bool,
    excluded_dirs: set[str],
    sort_mode: str,
) -> list[SourcePdf]:
    iterator = input_dir.rglob("*.pdf") if recursive else input_dir.glob("*.pdf")
    output_resolved = output.resolve()
    records: list[SourcePdf] = []

    for pdf_path in iterator:
        if not pdf_path.is_file() or pdf_path.resolve() == output_resolved:
            continue
        if recursive:
            parent_parts = pdf_path.relative_to(input_dir).parts[:-1]
            if any(part in excluded_dirs for part in parent_parts):
                continue
        records.append(
            SourcePdf(
                path=pdf_path,
                sort_key=read_pdf_sort_key(pdf_path, sort_mode),
            )
        )

    records.sort(key=lambda record: record.sort_key)
    return records


def require_pdftoppm(explicit_path: str | None) -> str:
    candidate = explicit_path or shutil.which("pdftoppm")
    if not candidate:
        raise SystemExit("pdftoppm was not found. Install Poppler or use --pdftoppm.")
    if not Path(candidate).is_file() and not shutil.which(candidate):
        raise SystemExit(f"pdftoppm not found at: {candidate}")
    return candidate


def render_first_page(pdf_path: Path, prefix: Path, dpi: int, pdftoppm: str) -> Path:
    result = subprocess.run(
        [
            pdftoppm,
            "-f",
            "1",
            "-l",
            "1",
            "-singlefile",
            "-png",
            "-r",
            str(dpi),
            str(pdf_path),
            str(prefix),
        ],
        check=False,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        detail = result.stderr.strip() or result.stdout.strip()
        raise RuntimeError(f"pdftoppm failed for {pdf_path.name}: {detail}")
    rendered = Path(f"{prefix}.png")
    if not rendered.is_file():
        raise RuntimeError(f"pdftoppm did not create {rendered}")
    return rendered


def detect_content_box(image: Image.Image, margin_pt: float, dpi: int) -> tuple[int, int, int, int]:
    """Find the top document block and ignore a separate footer/page number."""
    gray = image.convert("L")
    thumb_width = min(600, gray.width)
    thumb_height = max(1, round(gray.height * thumb_width / gray.width))
    thumb = gray.resize((thumb_width, thumb_height), Image.Resampling.LANCZOS)
    mask = thumb.point(lambda pixel: 255 if pixel < 248 else 0)
    pixels = mask.load()

    row_counts = [
        sum(1 for x in range(thumb_width) if pixels[x, y])
        for y in range(thumb_height)
    ]
    content_rows = [y for y, count in enumerate(row_counts) if count >= 3]
    if not content_rows:
        raise ValueError("no non-white content detected")

    max_gap = max(24, round(thumb_height * 0.08))
    groups: list[tuple[int, int]] = []
    group_start = previous = content_rows[0]
    for row in content_rows[1:]:
        if row > previous + max_gap:
            groups.append((group_start, previous))
            group_start = row
        previous = row
    groups.append((group_start, previous))

    main_top, main_bottom = groups[0]
    column_counts = [
        sum(1 for y in range(main_top, main_bottom + 1) if pixels[x, y])
        for x in range(thumb_width)
    ]
    content_columns = [x for x, count in enumerate(column_counts) if count >= 2]
    if not content_columns:
        raise ValueError("no horizontal content detected")

    margin_px = round(margin_pt * dpi / 72)
    scale_x = image.width / thumb_width
    scale_y = image.height / thumb_height
    left = max(0, math.floor(content_columns[0] * scale_x) - margin_px)
    right = min(
        image.width,
        math.ceil((content_columns[-1] + 1) * scale_x) + margin_px,
    )
    top = max(0, math.floor(main_top * scale_y) - margin_px)
    bottom = min(
        image.height,
        math.ceil((main_bottom + 1) * scale_y) + margin_px,
    )
    if right <= left or bottom <= top:
        raise ValueError("detected an invalid crop box")
    return left, top, right, bottom


def prepare_pdf(
    record: SourcePdf,
    index: int,
    work_dir: Path,
    dpi: int,
    margin_pt: float,
    pdftoppm: str,
) -> PreparedPdf:
    prefix = work_dir / f"source_{index:03d}"
    rendered = render_first_page(record.path, prefix, dpi, pdftoppm)
    with Image.open(rendered) as source_image:
        image = source_image.convert("RGB")
        crop_box = detect_content_box(image, margin_pt, dpi)
        cropped = image.crop(crop_box)
        cropped_path = work_dir / f"cropped_{index:03d}.png"
        cropped.save(cropped_path, optimize=True)
    return PreparedPdf(record, cropped_path, crop_box)


def fit_within(image_path: Path, max_width: float, max_height: float) -> tuple[float, float]:
    with Image.open(image_path) as image:
        aspect = image.width / image.height
    width = max_width
    height = width / aspect
    if height > max_height:
        height = max_height
        width = height * aspect
    return width, height


def write_output(
    items: list[PreparedPdf],
    output: Path,
    title: str,
    cell_padding_pt: float,
) -> int:
    page_width, page_height = landscape(A4)
    cell_width = page_width / 2
    cell_height = page_height / 2
    pdf = canvas.Canvas(
        str(output),
        pagesize=(page_width, page_height),
        pageCompression=1,
    )
    pdf.setTitle(title)
    pdf.setAuthor("Codex")
    pdf.setSubject("A4 landscape itinerary sheets, four per page, cross-cut guides")

    page_count = 0
    for group_start in range(0, len(items), 4):
        page_count += 1
        group = items[group_start : group_start + 4]
        for slot, item in enumerate(group):
            draw_width, draw_height = fit_within(
                item.image_path,
                cell_width - 2 * cell_padding_pt,
                cell_height - 2 * cell_padding_pt,
            )
            row, column = divmod(slot, 2)
            cell_x = column * cell_width
            cell_y = page_height - (row + 1) * cell_height
            draw_x = cell_x + (cell_width - draw_width) / 2
            draw_y = cell_y + (cell_height - draw_height) / 2
            pdf.drawImage(
                ImageReader(str(item.image_path)),
                draw_x,
                draw_y,
                width=draw_width,
                height=draw_height,
                preserveAspectRatio=True,
                mask="auto",
            )

        pdf.saveState()
        pdf.setStrokeColorRGB(0.62, 0.62, 0.62)
        pdf.setLineWidth(0.6)
        pdf.setDash(3, 2)
        pdf.line(page_width / 2, 0, page_width / 2, page_height)
        pdf.line(0, page_height / 2, page_width, page_height / 2)
        pdf.restoreState()
        pdf.showPage()

    pdf.save()
    return page_count


def validate_output(
    output: Path,
    expected_pages: int,
    pdftoppm: str,
    work_dir: Path,
) -> None:
    reader = PdfReader(str(output))
    if len(reader.pages) != expected_pages:
        raise RuntimeError(
            f"output has {len(reader.pages)} pages; expected {expected_pages}"
        )

    expected_width, expected_height = landscape(A4)
    for page_number, page in enumerate(reader.pages, 1):
        width = float(page.mediabox.width)
        height = float(page.mediabox.height)
        if abs(width - expected_width) > 1 or abs(height - expected_height) > 1:
            raise RuntimeError(
                f"page {page_number} is {width:.2f}x{height:.2f}pt, "
                f"expected A4 landscape {expected_width:.2f}x{expected_height:.2f}pt"
            )

    verify_prefix = work_dir / "verify"
    result = subprocess.run(
        [pdftoppm, "-png", "-r", "72", str(output), str(verify_prefix)],
        check=False,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        detail = result.stderr.strip() or result.stdout.strip()
        raise RuntimeError(f"output verification render failed: {detail}")
    rendered_pages = sorted(work_dir.glob("verify-*.png"))
    if len(rendered_pages) != expected_pages:
        raise RuntimeError(
            f"verification rendered {len(rendered_pages)} pages; "
            f"expected {expected_pages}"
        )
    for rendered in rendered_pages:
        with Image.open(rendered) as image:
            non_white = image.convert("L").point(
                lambda pixel: 255 if pixel < 250 else 0
            )
            if non_white.getbbox() is None:
                raise RuntimeError(f"blank verification page: {rendered.name}")


def print_summary(items: Iterable[PreparedPdf], output: Path, page_count: int) -> None:
    print(f"Output: {output}")
    print(f"Pages: {page_count}")
    print("Order:")
    for index, item in enumerate(items, 1):
        left, top, right, bottom = item.crop_box
        crop_size = f"{right - left}x{bottom - top}"
        print(f"  {index}. {item.source.path.name} ({crop_size})")


def configure_console() -> None:
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8", errors="replace")


def main() -> int:
    configure_console()
    args = parse_args()
    input_dir = args.input_dir.resolve()
    if not input_dir.is_dir():
        raise SystemExit(f"Input directory not found: {input_dir}")
    if args.dpi < 150:
        raise SystemExit("--dpi must be at least 150")
    if args.margin_pt < 0 or args.cell_padding_pt < 0:
        raise SystemExit("Margins and padding must be non-negative")

    output = (
        args.output.resolve()
        if args.output
        else input_dir / f"{input_dir.name}_itinerary_A4.pdf"
    )
    output.parent.mkdir(parents=True, exist_ok=True)
    pdftoppm = require_pdftoppm(args.pdftoppm)

    records = discover_pdfs(
        input_dir=input_dir,
        output=output,
        recursive=args.recursive,
        excluded_dirs=set(args.exclude_dir),
        sort_mode=args.sort,
    )
    if not records:
        raise SystemExit(f"No PDF files found in: {input_dir}")

    print(f"Found {len(records)} PDF file(s).")
    with tempfile.TemporaryDirectory(prefix="itinerary_pdf_sheet_") as temp_name:
        work_dir = Path(temp_name)
        prepared = []
        for index, record in enumerate(records, 1):
            print(f"Preparing {index}/{len(records)}: {record.path.name}")
            prepared.append(
                prepare_pdf(
                    record=record,
                    index=index,
                    work_dir=work_dir,
                    dpi=args.dpi,
                    margin_pt=args.margin_pt,
                    pdftoppm=pdftoppm,
                )
            )

        page_count = write_output(
            items=prepared,
            output=output,
            title=args.title,
            cell_padding_pt=args.cell_padding_pt,
        )
        validate_output(
            output=output,
            expected_pages=page_count,
            pdftoppm=pdftoppm,
            work_dir=work_dir,
        )
        print_summary(prepared, output, page_count)
    return 0


if __name__ == "__main__":
    sys.exit(main())
