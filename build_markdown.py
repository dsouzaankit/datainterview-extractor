"""Turn the JSON from extract_datainterview.js into Markdown files.

Usage:
    python build_markdown.py datainterview_<role>_<difficulty>.json [more.json ...] [--out DIR] [--force]
    python build_markdown.py <combined.json> --index-only [--out DIR]      # rewrite only the index
    python build_markdown.py --one <record.json> --name <role>_<difficulty> [--out DIR]
                                                                     # write one question's file

For each JSON (e.g. datainterview_ai_engineer_hard.json) writes:
    <out>/<role>_<difficulty>/<topic>/<pos>-<num>-<slug>.md   one file per question
                                       (<pos> = position in the site's list, e.g. 005)
    <out>/<role>_<difficulty>.md                       index grouped by topic, with checkboxes
<out> defaults to the Questions folder beside extraction_script.
An existing index that this tool did not create is never overwritten unless --force is given;
the new index is written as <role>_<difficulty>.extracted.md instead.
Standard library only.
"""
from __future__ import annotations

import argparse
import os
import json
import re
from urllib.parse import quote
from html.parser import HTMLParser
from pathlib import Path

TOPIC_ORDER = ["System Design", "Data Pipeline", "Data Modeling", "Data Warehouse",
               "Cloud Infrastructure", "General", "Behavioral"]


# --------------------------------------------------------------------------- HTML -> Markdown
class _MD(HTMLParser):
    """Small HTML-to-Markdown converter for the site's prose blocks."""

    BLOCK = {"p", "div", "section", "article", "header", "footer", "figure"}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.out: list[str] = []
        self.lists: list[list] = []          # stack of [kind, counter]
        self.pre = 0
        self.code_inline = 0
        self.link: list[str | None] = []
        self.table: list[list[list[str]]] | None = None
        self.cell: list[str] | None = None
        self.skip = 0                        # inside svg/script/style/button
        self.fence_nl = False                # opened ``` but language/newline not written yet
        # read-only CodeMirror viewers (code samples in statements): header label + gutter + one div per line
        self.divs: list[str | None] = []     # role of each open <div>: 'skip', 'cm', 'line' or None
        self.cm = 0                          # inside a .cm-editor
        self.want_label = False              # saw the header's code icon: the next .font-mono span is the language
        self.in_label = False
        self.cm_lang = ""
        # KaTeX math: a hidden MathML copy (with the LaTeX source) plus a visible HTML copy; keep only the source
        self.katex = 0                       # span depth inside a .katex
        self.katex_display = 0               # inside a .katex-display (a formula on its own line)
        self.in_tex = False
        self.tex = ""

    # helpers
    def w(self, s: str):
        if self.cell is not None:
            self.cell.append(s)
        else:
            self.out.append(s)

    def nl(self, n: int = 2):
        if self.cell is not None:
            self.cell.append(" ")
            return
        text = "".join(self.out)
        stripped = text.rstrip(" ")
        have = len(stripped) - len(stripped.rstrip("\n"))
        if stripped and have < n:
            self.out = [stripped + "\n" * (n - have)]
        elif stripped:
            self.out = [stripped]

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        cls = a.get("class", "") or ""
        if self.katex:
            if tag == "span":
                self.katex += 1
            elif tag == "annotation" and "tex" in (a.get("encoding") or ""):
                self.in_tex = True
            return
        if tag == "span" and not self.skip:
            classes = cls.split()
            if "katex-display" in classes:
                self.katex_display += 1
            elif "katex" in classes:
                self.katex = 1; self.tex = ""
                return
        if tag == "div":
            role = None
            if self.skip:
                pass
            elif "cm-gutters" in cls or "cm-announced" in cls or "cm-panels" in cls:
                role = "skip"; self.skip += 1                    # line numbers, fold markers, screen-reader text
            elif "cm-editor" in cls:
                role = "cm"; self.cm += 1
                self.nl(); self.pre += 1; self.fence_nl = False
                self.w("```" + re.sub(r"[^\w+-]", "", self.cm_lang.strip().lower()) + "\n")
                self.cm_lang = ""
            elif self.cm and "cm-line" in cls:
                role = "line"
            self.divs.append(role)
            if role or self.skip or self.cm:                     # wrappers inside an editor add no breaks
                return
        if tag == "svg" and "lucide-code" in cls:
            self.want_label = True
        if tag == "span" and self.want_label and "font-mono" in cls and not self.skip:
            self.in_label = True; self.cm_lang = ""
            return
        if tag in ("svg", "script", "style", "button", "noscript"):
            self.skip += 1
            return
        if self.skip:
            return
        if tag in ("h1", "h2", "h3", "h4", "h5", "h6"):
            self.nl(); self.w("#" * max(3, int(tag[1])) + " ")   # keep below the file's ## sections
        elif tag in self.BLOCK:
            if not self.lists:
                self.nl()
        elif tag == "br":
            if not self.cm:                                      # an empty CodeMirror line holds a <br>
                self.w("  \n")
        elif tag == "hr":
            self.nl(); self.w("---"); self.nl()
        elif tag in ("strong", "b"):
            self.w("**")
        elif tag in ("em", "i"):
            self.w("*")
        elif tag == "code":
            if not self.pre:
                self.code_inline += 1; self.w("`")
            elif self.fence_nl:
                m = re.search(r"language-([\w+-]+)", a.get("class", "") or "")
                if m:
                    self.w(m.group(1))
        elif tag == "pre":
            self.nl(); self.pre += 1
            m = re.search(r"language-([\w+-]+)", a.get("class", "") or "")
            self.w("```" + (m.group(1) if m else ""))
            self.fence_nl = not m
        elif tag in ("ul", "ol"):
            if not self.lists:
                self.nl()
            else:
                self.nl(1)
            self.lists.append([tag, 0])
        elif tag == "li":
            self.nl(1)
            indent = "".join("   " if k == "ol" else "  " for k, _ in self.lists[:-1])
            if self.lists and self.lists[-1][0] == "ol":
                self.lists[-1][1] += 1
                self.w(f"{indent}{self.lists[-1][1]}. ")
            else:
                self.w(f"{indent}- ")
        elif tag == "blockquote":
            self.nl(); self.w("> ")
        elif tag == "a":
            self.link.append(a.get("href")); self.w("[")
        elif tag == "img":
            alt = a.get("alt", "")
            src = a.get("src", "")
            if src:
                self.w(f"![{alt}]({src})")
        elif tag == "table":
            self.nl(); self.table = []
        elif tag == "tr" and self.table is not None:
            self.table.append([])
        elif tag in ("td", "th") and self.table is not None:
            self.cell = []

    def handle_endtag(self, tag):
        if self.katex:
            if tag == "annotation":
                self.in_tex = False
            elif tag == "span":
                self.katex -= 1
                if not self.katex:
                    tex = self.tex.strip()
                    if tex and self.katex_display:
                        self.nl(); self.w(f"$$\n{tex}\n$$"); self.nl()
                    elif tex:
                        self.w(f"${tex}$")
            return
        if tag == "span" and self.katex_display and not self.skip:
            # a .katex-display wraps exactly one .katex; its closing tag comes right after it
            self.katex_display -= 1
        if tag == "div" and self.divs:
            role = self.divs.pop()
            if role == "skip":
                self.skip = max(0, self.skip - 1); return
            if role == "line":
                self.w("\n"); return
            if role == "cm":
                self.cm -= 1; self.pre = max(0, self.pre - 1)
                text = "".join(self.out).rstrip("\n")
                self.out = [text + "\n```"]
                self.nl(); return
            if self.cm:
                return
        if tag == "span" and self.in_label:
            self.in_label = False; self.want_label = False
            return
        if tag in ("svg", "script", "style", "button", "noscript"):
            self.skip = max(0, self.skip - 1)
            return
        if self.skip:
            return
        if tag in ("h1", "h2", "h3", "h4", "h5", "h6"):
            self.nl()
        elif tag in self.BLOCK:
            if not self.lists:
                self.nl()
        elif tag in ("strong", "b"):
            self.w("**")
        elif tag in ("em", "i"):
            self.w("*")
        elif tag == "code":
            if not self.pre and self.code_inline:
                self.code_inline -= 1; self.w("`")
        elif tag == "pre":
            if self.fence_nl:
                self.w("\n"); self.fence_nl = False
            self.pre = max(0, self.pre - 1)
            text = "".join(self.out).rstrip("\n")
            self.out = [text + "\n```"]
            self.nl()
        elif tag in ("ul", "ol"):
            if self.lists:
                self.lists.pop()
            if not self.lists:
                self.nl()
        elif tag == "blockquote":
            self.nl()
        elif tag == "a":
            href = self.link.pop() if self.link else None
            self.w(f"]({href})" if href else "]")
        elif tag in ("td", "th") and self.table is not None and self.cell is not None:
            self.table[-1].append(re.sub(r"\s+", " ", "".join(self.cell)).strip().replace("|", "\\|"))
            self.cell = None
        elif tag == "table" and self.table is not None:
            rows = [r for r in self.table if r]
            self.table = None
            if rows:
                width = max(len(r) for r in rows)
                rows = [r + [""] * (width - len(r)) for r in rows]
                lines = ["| " + " | ".join(rows[0]) + " |", "|" + "---|" * width]
                lines += ["| " + " | ".join(r) + " |" for r in rows[1:]]
                self.w("\n".join(lines))
            self.nl()

    def handle_data(self, data):
        if self.katex:
            if self.in_tex:
                self.tex += data
            return
        if self.in_label:
            self.cm_lang += data
            return
        if self.skip:
            return
        if self.pre:
            if self.fence_nl or not "".join(self.out[-1:]).endswith("\n") and "".join(self.out).rstrip(" ").endswith(("```",)) :
                self.w("\n"); self.fence_nl = False
            self.w(data)
            return
        data = re.sub(r"\s+", " ", data)
        if not data.strip() and (not self.out or "".join(self.out[-1:]).endswith(("\n", " "))):
            return
        self.w(data)


def html_to_md(fragment: str | None) -> str:
    if not fragment:
        return ""
    p = _MD()
    p.feed(fragment)
    p.close()
    text = "".join(p.out)
    text = re.sub(r"[ \t]+\n", "\n", text)
    text = re.sub(r"\n{3,}", "\n\n", text)
    return text.strip()          # entities were already decoded by the parser (convert_charrefs)


# --------------------------------------------------------------------------- files
def slugify(s: str) -> str:
    return re.sub(r"[^a-z0-9]+", "_", s.lower()).strip("_") or "other"


LIB_LABELS = {"mysql": "MySQL", "postgres": "PostgreSQL", "oracle": "Oracle SQL", "tsql": "SQL Server (T-SQL)",
              "snowflake": "Snowflake SQL", "spark_sql": "Spark SQL", "pandas": "Pandas", "polars": "Polars",
              "pyspark": "PySpark", "r_dplyr": "R (dplyr)", "python": "Python", "cpp": "C++", "java": "Java",
              "javascript": "JavaScript", "typescript": "TypeScript", "csharp": "C#", "numpy": "NumPy"}


def _header(q: dict) -> tuple[str, str]:
    companies = q.get("meta", {}).get("Companies") or q.get("companies") or []
    level = ", ".join(q.get("meta", {}).get("Levels") or [])
    title = q.get("heading") or f"{q['num']}. {q['title']}"
    lib = q.get("library")
    first = (f"**Company:** {', '.join(companies) or '—'} · **Topic:** {q.get('topic', '')} · "
             f"**Difficulty:** {(q.get('difficulty') or '').title()}"
             + (f" · **Level:** {level}" if level else "")
             + (f" · **Language:** {LIB_LABELS.get(lib, lib)}" if q.get("section") == "coding" and lib else ""))
    parts = [first, f"**Source:** {q.get('url', '')}"]
    if q.get("playlist"):
        parts.append(f"**Playlist:** [{q.get('playlistTitle') or q['playlist']}]"
                     f"(https://www.datainterview.com/coding/playlist/{q['playlist']}) · {q.get('topic', '')}")
    roles = q.get("meta", {}).get("Roles")
    tags = q.get("meta", {}).get("Tags")
    if roles:
        parts.append(f"**Roles:** {', '.join(roles)}")
    if tags:
        parts.append(f"**Tags:** {', '.join(tags)}")
    if q.get("libraryNote"):
        parts.append(f"_Note: {q['libraryNote']}._")
    return f"# {title}", "  \n".join(parts)


def _hints(q: dict) -> list[str]:
    hints = [h for h in q.get("hints", []) if h.get("html")]
    out = []
    if hints:
        out.append("## Hints")
        for h in hints:
            out.append(f"<details><summary>{h['label']}</summary>\n\n{html_to_md(h['html'])}\n\n</details>")
    return out


def _no_solution(q: dict) -> str:
    if q.get("noSolution"):
        return f'_(No solution on the site yet: it says "{q["noSolution"]}".)_'
    return "_(solution not captured)_"


def _similar(q: dict) -> list:
    """'Similar Questions' box: site links (the site gives no hrefs; slugs are the titles in slug form)."""
    items = [x for x in q.get("similar") or [] if x.get("title")]
    if not items:
        return []
    base = f"https://www.datainterview.com/{'coding' if q.get('section') == 'coding' else 'questions'}/"
    lines = []
    for x in items:
        extra = " · ".join(v for v in (x.get("difficulty", "").title(), x.get("topic", "")) if v)
        link = f"[{x['title']}]({base}{x['slug']})" if x.get("slug") else x["title"]
        lines.append(f"- {link}" + (f" · {extra}" if extra else ""))
    return ["### Similar Questions", "\n".join(lines)]


def render_coding(q: dict) -> str:
    """Coding problem: Description tab (+ schemas, constraints, hints, starter code), Database tab, Solution tab."""
    title, header = _header(q)
    body = [title, header, "## Description", html_to_md(q.get("statementHtml")) or "_(not captured)_"]
    if q.get("schemaHtml"):
        body += ["### Tables and expected output", html_to_md(q["schemaHtml"])]
    contract = [c for c in q.get("contract") or [] if c.get("items")]
    if contract:
        rows = ["| | Name | Type |", "|---|---|---|"]
        for col in contract:
            for i, it in enumerate(col["items"]):
                cell = lambda t: (t or "").replace("|", "\\|")
                rows.append(f"| {col.get('label', '') if i == 0 else ''} | `{cell(it.get('name'))}` | {cell(it.get('type'))} |")
        body += ["### Function contract", "\n".join(rows)]
    examples = q.get("examples") or []
    if examples:
        body.append("### Examples")
        for n, ex in enumerate(examples, 1):
            body.append(f"#### {ex.get('label') or f'Example {n}'}")
            for part in ex.get("parts") or []:
                if part.get("label"):
                    body.append(f"##### {part['label']}")            # Input / Output (/ Explanation)
                txt = part.get("text", "")
                if part.get("code"):
                    fence = "````" if "```" in txt else "```"
                    body.append(f"{fence}\n{txt}\n{fence}")
                else:
                    body.append(txt)
    if q.get("constraintsHtml"):
        body.append(html_to_md(q["constraintsHtml"]))          # carries its own "Constraints" heading
    for sec in q.get("extraSections") or []:
        md = html_to_md(sec.get("html"))
        if md:
            body.append(md if md.lstrip().startswith("#") else f"### {sec.get('title', '')}\n\n{md}")
    body += _hints(q)
    body += _similar(q)
    starter = q.get("starterCode") or {}
    if starter.get("code", "").strip():
        body += ["## Starter code", f"```{starter.get('lang', '')}\n{starter['code'].rstrip()}\n```"]
    if q.get("databaseHtml"):
        body += ["## Database", html_to_md(q["databaseHtml"])]
    body.append("## Solution")
    body.append(html_to_md(q.get("solutionHtml")) or _no_solution(q))
    return "\n\n".join(body).rstrip() + "\n"


def render_question(q: dict) -> str:
    if q.get("section") == "coding":
        return render_coding(q)
    companies = q.get("meta", {}).get("Companies") or q.get("companies") or []
    level = ", ".join(q.get("meta", {}).get("Levels") or [])
    title = q.get("heading") or f"{q['num']}. {q['title']}"
    parts = [f"# {title}",
             f"**Company:** {', '.join(companies) or '—'} · **Topic:** {q.get('topic', '')} · "
             f"**Difficulty:** {q.get('difficulty', '').title()}" + (f" · **Level:** {level}" if level else ""),
             f"**Source:** {q.get('url', '')}"]
    roles = q.get("meta", {}).get("Roles")
    tags = q.get("meta", {}).get("Tags")
    if roles:
        parts.append(f"**Roles:** {', '.join(roles)}")
    if tags:
        parts.append(f"**Tags:** {', '.join(tags)}")
    header = "  \n".join(parts[1:])
    body = [parts[0], header, "## Question", html_to_md(q.get("statementHtml")) or "_(not captured)_"]
    hints = [h for h in q.get("hints", []) if h.get("html")]
    if hints:
        body.append("## Hints")
        for h in hints:
            body.append(f"<details><summary>{h['label']}</summary>\n\n{html_to_md(h['html'])}\n\n</details>")
    body += _similar(q)
    body.append("## Solution")
    body.append(html_to_md(q.get("solutionHtml")) or _no_solution(q))
    return "\n\n".join(body).rstrip() + "\n"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("json_files", nargs="*")
    ap.add_argument("--out", default=str(Path(__file__).absolute().parent.parent / "Questions"),
                    help="output folder (default: the Questions folder beside extraction_script)")
    ap.add_argument("--force", action="store_true", help="overwrite an index this tool did not create")
    ap.add_argument("--index-only", action="store_true", help="rewrite the index, not the question files")
    ap.add_argument("--one", metavar="RECORD_JSON", help="write the file for a single question record")
    ap.add_argument("--name", help="list name (<role>_<difficulty>) for --one")
    ap.add_argument("--ticks-from", action="append", default=[], metavar="INDEX_MD",
                    help="also keep the boxes ticked in this earlier index (e.g. from a previous run's folder)")
    ap.add_argument("--folder", metavar="NAME",
                    help="write into <out>/NAME exactly (index <out>/NAME.md), e.g. a run's timestamp folder")
    ap.add_argument("--run-note", action="store_true",
                    help="mark the index as holding only the items captured in that run")
    ap.add_argument("--rebuild-note", action="store_true",
                    help="mark the index as rebuilt from every saved record of the list (run.ps1 -Rebuild)")
    ap.add_argument("--complete-note", action="store_true",
                    help="mark the index as the whole list, gathered over several runs (written by run.ps1 when a list completes)")
    ap.add_argument("--all-runs", action="store_true",
                    help="write <out>/all_runs.md: one index over every saved item, linking into the run folders")
    ap.add_argument("--search", action="append", default=[], metavar="DIR",
                    help="with --all-runs: also look for question files under DIR (older-layout folders)")
    ap.add_argument("--relink", metavar="INDEX_MD", help="mark links to files that no longer exist (after cleanup)")
    ap.add_argument("--lesson", metavar="RECORD_JSON", help="write one Roadmap course lesson's Markdown into --out")
    ap.add_argument("--course-index", metavar="COMBINED_JSON", help="write a course's _index.md into --out")
    ap.add_argument("--with-lessons", action="store_true", help="with --course-index: also (re)write every lesson's Markdown")
    args = ap.parse_args()
    if args.lesson:
        q = json.loads(Path(args.lesson).read_text(encoding="utf-8"))
        folder = Path(args.out).name
        print(write_lesson(q, Path(args.out), course_title_of(folder)))
        return
    if args.course_index:
        print(build_course_index(Path(args.course_index), Path(args.out), args.with_lessons))
        return
    if args.relink:
        print(f"{relink(Path(args.relink))} link(s) marked as removed in {args.relink}")
        return
    if args.all_runs:
        for jf in args.json_files:
            print(build_all_runs(Path(jf), Path(args.out), args.search))
        return
    if args.one:
        if not (args.name or args.folder):
            ap.error("--one needs --name or --folder")
        q = json.loads(Path(args.one).read_text(encoding="utf-8"))
        print(write_question(q, Path(args.out), args.folder or slugify(args.name)))
        return
    if not args.json_files:
        ap.error("give a JSON file, or --one")
    for jf in args.json_files:
        build(Path(jf), Path(args.out), args.force, args.index_only, [Path(t) for t in args.ticks_from],
              folder=args.folder, run_note=args.run_note or args.rebuild_note or args.complete_note,
              rebuilt=args.rebuild_note, complete=args.complete_note)


def question_rel(q: dict) -> Path:
    """<topic>/<pos>-<num>-<slug>.md; <pos> is the position in the site's list, zero-padded so files sort
    in display order. Records without a position (very old captures) keep <num>-<slug>.md."""
    stem = f"{q['num']}-{q['slug']}"
    if q.get("pos"):
        width = max(3, len(str(q.get("listTotal") or 0)))
        stem = f"{int(q['pos']):0{width}d}-{stem}"
    return Path(slugify(q.get("topic") or "Other")) / f"{stem}.md"


FOLDER_MARK = ".datainterview-extract"


def target_name(out: Path, name: str) -> str:
    """Folder name to write into: <name>, unless that folder exists and was made by something else
    (no marker file, no index of ours) -> <name>.extracted, so other files are never overwritten."""
    d = out / name
    ours = (d / FOLDER_MARK).exists() or (
        (out / f"{name}.md").exists() and is_ours((out / f"{name}.md").read_text(encoding="utf-8", errors="replace")))
    if d.exists() and not ours and any(d.iterdir()):
        name = f"{name}.extracted"
        d = out / name
    d.mkdir(parents=True, exist_ok=True)
    (d / FOLDER_MARK).write_text("Folder written by extraction_script/build_markdown.py\n", encoding="utf-8")
    return name


def write_question(q: dict, out: Path, name: str) -> Path:
    name = target_name(out, name)
    path = out / name / question_rel(q)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(render_question(q), encoding="utf-8")   # whole-file write
    # drop this question's file under an older name (no position, or a position that has since moved)
    old = re.compile(r"^(\d+-)?" + re.escape(f"{q['num']}-{q['slug']}") + r"\.md$")
    for f in path.parent.glob(f"*{q['slug']}.md"):
        if f.name != path.name and old.match(f.name):
            f.unlink()
    return path


MARKER = "<!-- generated by extraction_script/build_markdown.py -->"


def is_ours(text: str) -> bool:
    """An index this tool wrote: current mark, or the one from when the scripts lived in _tools."""
    return "<!-- generated by " in text and "build_markdown.py -->" in text


def build(json_path: Path, out: Path, force: bool, index_only: bool = False, ticks_from: list | None = None,
          folder: str | None = None, run_note: bool = False, rebuilt: bool = False, complete: bool = False):
    data = json.loads(json_path.read_text(encoding="utf-8"))
    qs = data["questions"]
    order = {slug: i + 1 for i, slug in enumerate(data.get("order") or [])}
    for q in qs:                                   # positions for records saved before they were recorded
        if order.get(q.get("slug")):
            q["pos"] = order[q["slug"]]
            q["listTotal"] = len(order)
    name = data.get("name") or f"{data.get('role') or 'questions'}_{data.get('difficulty') or 'all'}"
    name = target_name(out, folder or slugify(name))
    qdir = out / name

    by_topic: dict[str, list[dict]] = {}
    for q in qs:
        topic = q.get("topic") or "Other"
        if not index_only:
            write_question(q, out, name)
        q["_rel"] = f"{name}/{question_rel(q).as_posix()}"
        by_topic.setdefault(topic, []).append(q)

    playlist = data.get("playlist") or next((q.get("playlist") for q in qs if q.get("playlist")), "")
    if playlist:      # keep the playlist's own group order (by each group's first position)
        topics = sorted(by_topic, key=lambda t: min(int(q.get("pos") or 10 ** 6) for q in by_topic[t]))
    else:
        topics = sorted(by_topic, key=lambda t: (TOPIC_ORDER.index(t) if t in TOPIC_ORDER else 99, t))
    missing_sol = [q for q in qs if not q.get("solutionHtml")]
    filters = data.get("filters") or {"roles": data.get("role"), "difficulty": data.get("difficulty")}
    query = "&".join(f"{k}={v}" for k, v in filters.items() if v and v != "all")
    role_title = " ".join(w.upper() if w in ("ai", "ml", "bi") else w.title()
                          for w in (data.get("role") or "").split("_"))
    kind = "Coding" if data.get("section") == "coding" else "Questions"
    if playlist:
        ptitle = next((q.get("playlistTitle") for q in qs if q.get("playlistTitle")), playlist)
        heading = f"# Coding Playlist: {ptitle} ({len(qs)})"
        source = f"https://www.datainterview.com/coding/playlist/{playlist}"
    else:
        heading = f"# {role_title} {kind}: {(data.get('difficulty') or 'all').title()} ({len(qs)})"
        source = f"https://www.datainterview.com/{'coding' if kind == 'Coding' else 'questions'}?{query}"
    lines = [heading, MARKER, "",
             f"Source: {source}  ",
             f"Captured {data.get('capturedAt', '')[:10]} with `extraction_script/extract_datainterview.js`. "
             f"{len(qs)} of {data.get('total', len(qs))} questions captured"
             + (f"; {len(missing_sol)} without a solution." if missing_sol else "."), ""]
    if complete:
        name = re.sub(r"_complete$", "", name)   # the run that finished the list
        lines[0] += f" · complete {name}"
        lines += [f"Every item of this list, gathered over several runs and written together when run `{name}` "
                  f"finished the list. The earlier run folders beside it hold the same items as each run captured them.", ""]
    elif rebuilt:
        lines[0] += f" · rebuilt {name}"
        lines += [f"Rebuilt in `{name}` from every record saved for this list (`run.ps1 -Rebuild`), without visiting "
                  f"the site, so items show what was captured when they were saved.", ""]
    elif run_note:
        lines[0] += f" · run {name}"
        lines += [f"This folder holds only the items captured in run `{name}`. Items from other runs of this list "
                  f"are in the other timestamped folders beside it.", ""]
    lines += ["| Topic | Count |", "|---|---|"]
    lines += [f"| {t} | {len(by_topic[t])} |" for t in topics]
    for t in topics:
        lines += ["", f"## {t} ({len(by_topic[t])})", ""]
        for q in sorted(by_topic[t], key=lambda x: (int(x.get("pos") or 10 ** 6), int(x["num"]))):
            comp = ", ".join(q.get("companies") or [])
            pos = f"{q['pos']}. " if q.get("pos") else ""
            lines.append(f"- [ ] {pos}[{q['title']}]({q['_rel']}) · {comp} · #{q['num']} · [site]({q.get('url', '')})")
    index = out / f"{name}.md"
    if index.exists() and not force and not is_ours(index.read_text(encoding="utf-8", errors="replace")):
        print(f"NOTE: {index.name} already exists and was not made by this tool; leaving it alone.")
        index = out / f"{name}.extracted.md"
    # keep the boxes you ticked in an earlier copy of this index
    # (matched on the slug in each line's site link, so ticks survive files being renamed)
    slug_of = lambda ln: (re.search(r"\[site\]\([^)]*/([^/?#)]+)(?:[?#][^)]*)?\)", ln) or [None, None])[1]
    ticked = set()
    for src in [index] + list(ticks_from or []):
        if src.exists():
            ticked |= {slug_of(ln) for ln in src.read_text(encoding="utf-8", errors="replace").splitlines()
                       if re.match(r"^- \[[xX]\] ", ln)} - {None}
    if ticked:
        lines = [ln.replace("- [ ] ", "- [x] ", 1) if ln.startswith("- [ ] ") and slug_of(ln) in ticked else ln
                 for ln in lines]
    index.write_text("\n".join(lines) + "\n", encoding="utf-8")

    if index_only:
        print(f"Index: {index} ({len(qs)} questions)")
        return
    print(f"Wrote {len(qs)} question files to {qdir}")
    print(f"Index: {index}")
    if missing_sol:
        print(f"{len(missing_sol)} without solution: " + ", ".join(q['num'] for q in missing_sol[:20]))


ALL_RUNS = "all_runs.md"
RUN_RE = re.compile(r"^\d{4}-\d\d-\d\d_\d{4}(\d\d)?(_complete)?$")   # _complete: the newest full copy of the list


def build_all_runs(json_path: Path, out: Path, search: list | None = None) -> Path:
    """Combined index <out>/all_runs.md over every saved item of the list. Each item links to its file in
    whichever run folder holds it (the newest, if several), searching <out>'s run folders and any older-layout
    folders given in `search`. Ticks from this index and from every run index under <out> are kept."""
    data = json.loads(json_path.read_text(encoding="utf-8"))
    qs = data["questions"]
    order = {slug: i + 1 for i, slug in enumerate(data.get("order") or [])}
    for q in qs:
        if order.get(q.get("slug")):
            q["pos"], q["listTotal"] = order[q["slug"]], len(order)

    # every question file we can link to: run folders under <out>, plus older-layout list folders
    roots = [(d.name, d) for d in out.glob("*") if d.is_dir() and RUN_RE.match(d.name)]
    roots += [(Path(x).parent.name, Path(x)) for x in (search or []) if Path(x).is_dir()]
    files: dict[str, list[tuple[str, Path]]] = {}
    for run, root in roots:
        for f in root.rglob("*.md"):
            files.setdefault(f.name, []).append((run, f))

    def locate(q: dict):
        pat = re.compile(r"^(?:\d+-)?" + re.escape(f"{q['num']}-{q['slug']}") + r"\.md$")
        hits = [(run, f) for name, lst in files.items() if pat.match(name) for run, f in lst]
        return max(hits, key=lambda h: h[0]) if hits else (None, None)

    by_topic: dict[str, list[dict]] = {}
    for q in qs:
        by_topic.setdefault(q.get("topic") or "Other", []).append(q)
    playlist = data.get("playlist") or next((q.get("playlist") for q in qs if q.get("playlist")), "")
    if playlist:
        topics = sorted(by_topic, key=lambda t: min(int(q.get("pos") or 10 ** 6) for q in by_topic[t]))
    else:
        topics = sorted(by_topic, key=lambda t: (TOPIC_ORDER.index(t) if t in TOPIC_ORDER else 99, t))
    kind = "Coding" if data.get("section") == "coding" else "Questions"
    if playlist:
        ptitle = next((q.get("playlistTitle") for q in qs if q.get("playlistTitle")), playlist)
        heading = f"# Coding Playlist: {ptitle} ({len(qs)}) · all runs"
        source = f"https://www.datainterview.com/coding/playlist/{playlist}"
    else:
        filters = data.get("filters") or {"roles": data.get("role"), "difficulty": data.get("difficulty")}
        query = "&".join(f"{k}={v}" for k, v in filters.items() if v and v != "all")
        role_title = " ".join(w.upper() if w in ("ai", "ml", "bi") else w.title() for w in (data.get("role") or "").split("_"))
        heading = f"# {role_title} {kind}: {(data.get('difficulty') or 'all').title()} ({len(qs)}) · all runs"
        source = f"https://www.datainterview.com/{'coding' if kind == 'Coding' else 'questions'}?{query}"

    rows, missing, runs_used = {}, 0, set()
    for t in topics:
        for q in sorted(by_topic[t], key=lambda x: (int(x.get("pos") or 10 ** 6), int(x["num"] or 0))):
            run, f = locate(q)
            pos = f"{q['pos']}. " if q.get("pos") else ""
            comp = ", ".join(q.get("companies") or [])
            site = f"[site]({q.get('url', '')})"
            if f:
                runs_used.add(run)
                rel = Path(os.path.relpath(f, out)).as_posix()
                rows.setdefault(t, []).append(f"- [ ] {pos}[{q['title']}]({rel}) · {comp} · #{q['num']} · run {run} · {site}")
            else:
                missing += 1
                rows.setdefault(t, []).append(f"- [ ] {pos}{q['title']} · {comp} · #{q['num']} · _(no Markdown file found)_ · {site}")
    lines = [heading, MARKER, "", f"Source: {source}  ",
             f"{len(qs)} of {data.get('total', len(qs))} items saved so far, across {len(runs_used)} run folder(s)."
             + (f" {missing} item(s) have no Markdown file (e.g. their run folder was removed)." if missing else ""), "",
             "Each run folder beside this file holds only what that run captured; this index lists them all.", "",
             "| Topic | Count |", "|---|---|"]
    lines += [f"| {t} | {len(by_topic[t])} |" for t in topics]
    for t in topics:
        lines += ["", f"## {t} ({len(by_topic[t])})", ""] + rows.get(t, [])

    # keep ticks: this index and every run index of this list (matched on the slug in the site link)
    slug_of = lambda ln: (re.search(r"\[site\]\([^)]*/([^/?#)]+)(?:[?#][^)]*)?\)", ln) or [None, None])[1]
    ticked = set()
    for src in [out / ALL_RUNS] + [f for f in out.glob("*.md") if f.name != ALL_RUNS]:
        txt = src.read_text(encoding="utf-8", errors="replace") if src.exists() else ""
        if is_ours(txt):
            ticked |= {slug_of(ln) for ln in txt.splitlines() if re.match(r"^- \[[xX]\] ", ln)} - {None}
    lines = [ln.replace("- [ ] ", "- [x] ", 1) if ln.startswith("- [ ] ") and slug_of(ln) in ticked else ln for ln in lines]
    out.mkdir(parents=True, exist_ok=True)
    target = out / ALL_RUNS
    target.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return target


def relink(index: Path) -> int:
    """After run folders are removed: turn links to files that no longer exist into plain text."""
    if not index.exists():
        return 0
    n = 0
    def fix(m):
        nonlocal n
        if (index.parent / m.group(2)).exists():
            return m.group(0)
        n += 1
        return f"{m.group(1)} · _(Markdown removed with its run folder)_"
    lines = [re.sub(r"\[([^\]]+)\]\(([^)]+\.md)\)", fix, ln) if ln.startswith("- [") else ln
             for ln in index.read_text(encoding="utf-8", errors="replace").splitlines()]
    index.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return n


# --------------------------------------------------------------------------- Roadmap course lessons
def safe_name(s: str) -> str:
    """A lesson title as a file name; the same rule the course PDFs are named with."""
    s = re.sub(r'[<>:"/\\|?*\x00-\x1f]', " -", s or "")
    return re.sub(r"\s+", " ", s).strip()[:120].strip() or "lesson"


def lesson_name(q: dict) -> str:
    width = max(2, len(str(q.get("total") or 0)))
    return f"{int(q['num']):0{width}d} - {safe_name(q.get('title'))}.md"


def render_lesson(q: dict, course_title: str = "") -> str:
    lines = [f"# {q.get('title') or q.get('slug')}", MARKER, ""]
    head = []
    if course_title:
        head.append(f"**Course:** {course_title} · lesson {q.get('num')} of {q.get('total')}")
    head.append(f"**Source:** {q.get('url', '')}")
    lines += ["  \n".join(head), ""]
    if q.get("kind") == "guided":
        for i, st in enumerate(q.get("steps") or [], 1):
            lines += [f"## Step {i}: {st.get('label') or ''}".rstrip(": "), "", html_to_md(st.get("html")), ""]
        if q.get("notes"):
            lines += ["## Lesson notes", "", html_to_md(q["notes"]), ""]
    else:
        lines += [html_to_md(q.get("html")), ""]
    return re.sub(r"\n{3,}", "\n\n", "\n".join(lines)).rstrip() + "\n"


def course_title_of(folder: str) -> str:
    return re.sub(r"^\d+\s+", "", folder or "")


def write_lesson(q: dict, out: Path, course_title: str = "") -> Path:
    """Write NN - Title.md; drop an older file of ours with the same number (the title changed)."""
    out.mkdir(parents=True, exist_ok=True)
    target = out / lesson_name(q)
    prefix = lesson_name(q).split(" - ", 1)[0] + " - "
    for f in out.glob(prefix + "*.md"):
        if f.name != target.name and is_ours(f.read_text(encoding="utf-8", errors="replace")):
            f.unlink()
    text = render_lesson(q, course_title)
    if not target.exists() or target.read_text(encoding="utf-8", errors="replace") != text:
        target.unlink(missing_ok=True)          # delete first: network drives can revert in-place overwrites
        target.write_text(text, encoding="utf-8")
    return target


def build_course_index(json_path: Path, out: Path, with_lessons: bool = False) -> Path:
    """<out>/_index.md: every lesson of the course in order, linking its Markdown and PDF. Ticks are kept."""
    data = json.loads(json_path.read_text(encoding="utf-8"))
    title = course_title_of(data.get("courseFolder") or data.get("course") or "")
    recs = {q["slug"]: q for q in data.get("questions") or []}
    total = int(data.get("total") or len(recs))
    width = max(2, len(str(total)))
    rows = []
    for n, lesson in enumerate(data.get("lessons") or [], 1):
        q = recs.get(lesson["slug"])
        num = f"{n:0{width}d}"
        site = f"[site](https://www.datainterview.com{lesson.get('href', '')})"
        if q and with_lessons:
            write_lesson(q, out, title)
        md = out / lesson_name(q) if q else None
        pdf = next(iter(sorted(out.glob(f"{num} - *.pdf"))), None)
        name = (q or {}).get("title") or lesson.get("title") or lesson["slug"]
        link = f"[{name}]({quote(md.name)})" if md and md.exists() else name
        extra = [f"[PDF]({quote(pdf.name)})"] if pdf else []
        rows.append(f"- [ ] {n}. {link} · " + " · ".join(extra + [site]))
    lines = [f"# {title} ({total} lessons)", MARKER, "",
             f"Roadmap: {data.get('roadmapTitle', '')} · Source: https://www.datainterview.com/courses/{data.get('course', '')}  ",
             f"{len(recs)} of {total} lessons saved as Markdown; "
             f"{len(list(out.glob('*.pdf')))} PDF(s) in this folder.", ""] + rows
    target = out / "_index.md"
    slug_of = lambda ln: (re.search(r"\[site\]\([^)]*/([^/?#)]+)\)", ln) or [None, None])[1]
    if target.exists():
        old = target.read_text(encoding="utf-8", errors="replace")
        if is_ours(old):
            ticked = {slug_of(ln) for ln in old.splitlines() if re.match(r"^- \[[xX]\] ", ln)} - {None}
            lines = [ln.replace("- [ ] ", "- [x] ", 1) if ln.startswith("- [ ] ") and slug_of(ln) in ticked else ln for ln in lines]
    out.mkdir(parents=True, exist_ok=True)
    target.unlink(missing_ok=True)
    target.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return target


if __name__ == "__main__":
    main()
