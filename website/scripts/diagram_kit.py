"""Shapes for the developer diagrams: plain SVG text, no library and no script inside the pictures."""

from html import escape
from pathlib import Path
import textwrap

OUTPUT = Path(__file__).resolve().parents[1] / "static/img/developers"
INK, MUTED, BLUE, AMBER, GREEN = "#172554", "#475569", "#3459a6", "#b45309", "#166534"
SKY, MINT, SAND, GREY, LILAC, WHITE = "#eff6ff", "#ecfdf5", "#fff7ed", "#f1f5f9", "#eef2ff", "#ffffff"


def text(x, y, lines, *, size=18, color=INK, anchor="start", weight=400, mono=False, step=25, halo=False):
    if isinstance(lines, str):
        lines = [lines]
    spans = "".join(
        f'<tspan x="{x}" dy="{0 if i == 0 else step}">{escape(line)}</tspan>'
        for i, line in enumerate(lines)
    )
    extra = ' font-family="ui-monospace, SFMono-Regular, Menlo, Consolas, monospace"' if mono else ""
    if halo:
        extra += ' paint-order="stroke" stroke="#f8fafc" stroke-width="6" stroke-linejoin="round"'
    return (f'<text x="{x}" y="{y}" font-size="{size}" fill="{color}" '
            f'text-anchor="{anchor}" font-weight="{weight}"{extra}>{spans}</text>')


def rect(x, y, w, h, fill="#ffffff", stroke="#cbd5e1", radius=12):
    return (f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{radius}" '
            f'fill="{fill}" stroke="{stroke}"/>')


def arrow(x1, y1, x2, y2, *, reply=False):
    dash = ' stroke-dasharray="7 5"' if reply else ""
    return (f'<path d="M{x1},{y1} L{x2},{y2}" fill="none" stroke="#3459a6" '
            f'stroke-width="2" marker-end="url(#arrow)"{dash}/>')


def route(points, *, reply=False):
    """An arrow with corners."""
    dash = ' stroke-dasharray="7 5"' if reply else ""
    path = " L".join(f"{x},{y}" for x, y in points)
    return f'<path d="M{path}" fill="none" stroke="#3459a6" stroke-width="2" marker-end="url(#arrow)"{dash}/>'


def heading(title, subtitle):
    return [text(32, 44, title, size=28, weight=700), text(32, 76, subtitle, size=17, color=MUTED)]


def box(x, y, w, h, title, lines=(), fill=WHITE, *, size=17, small=14.5, stroke="#cbd5e1", mono=False):
    """A titled card. Lines that do not fit are a mistake in the diagram, so they are not cut."""
    if isinstance(lines, str):
        lines = [lines]
    return "".join([rect(x, y, w, h, fill, stroke), text(x + 14, y + 27, title, size=size, weight=650),
                    text(x + 14, y + 50, list(lines), size=small, color=MUTED, step=20, mono=mono) if lines else ""])


def wrap(value, width, size, *, mono=False):
    """Break a text into lines that fit `width` pixels."""
    return textwrap.wrap(value, max(8, int(width / (size * (0.60 if mono else 0.52)))), break_on_hyphens=False) or [""]


def svg(name, title, description, height, content):
    document = f'''<svg xmlns="http://www.w3.org/2000/svg" width="1000" height="{height}" viewBox="0 0 1000 {height}" role="img" aria-labelledby="title description">
<title id="title">{escape(title)}</title>
<desc id="description">{escape(description)}</desc>
<defs><marker id="arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 Z" fill="#3459a6"/></marker></defs>
<rect width="1000" height="{height}" rx="16" fill="#f8fafc"/>
<g font-family="system-ui, -apple-system, Segoe UI, sans-serif">
{''.join(content)}
</g></svg>
'''
    (OUTPUT / name).write_text(document, encoding="utf-8")
