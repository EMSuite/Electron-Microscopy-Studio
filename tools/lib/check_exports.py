#!/usr/bin/env python3
"""Reads the files a person exported, on a Mac or an iPad, as a script would, and says what a script could not use.

    tools/lib/check_exports.py [--absent NAME ...] [--shown SHOWN.tsv] <file or folder> ...
    tools/lib/check_exports.py --self-test

Python's standard library only, so it runs anywhere. Each file is checked by its kind:

  .csv   UTF-8 without a mark, LF lines and a last one; `#` lines only at the top; column names, one for one column; as many cells in every row
         as names; every column all numbers or all words (WORDS names the few that mix); no decimal comma, grouping or typographic minus in a cell or
         a `#` line, but for the names a person gave (NAMES, OWN_WORDS); the `# methods:` line as below.
  .xy    two numbers a line.
  .png   the chunks' checksums; `Description`, JSON or a sentence, without a decimal comma of the app's; the methods record.
  .json  JSON.
  the methods record: its schema, finite numbers, no decimal comma in a method, no unit behind a text ("object ImageList.1 px", #1282).

Any other kind is listed as not checked. With `--absent`, NAME and NAME without its extension must be nowhere in any file, nor in a file's name: that is
what "Leave out file names" promises.

SHOWN.tsv holds what the screen showed when the files were written, one text a line: `file<TAB>column<TAB>text`, for example
`grid particles.csv<TAB>length_nm<TAB>18,2 nm`. Some row of that column must round to the text, at the digits shown, a length in another prefix
(18.2 nm for a column in m) included. The column `*` is any. A point and a comma are both read as the decimal mark: the apps never group digits.

It prints one line per fault and exits 1; without a fault it prints what it read and exits 0. A run that finds no file to check is a fault.
"""
import argparse
import csv
import html
import io
import json
import math
import pathlib
import re
import struct
import sys
import tempfile
import zlib

# Columns that may hold a number in one row and words in the next. NAMES are the person's or a crystal's and are left as they are ("scan 1,5",
# "{333}, {511}"); SENTENCES are the app's, and a decimal comma in them is a fault.
NAMES = {"id", "label", "phase", "hkl", "family", "region", "edge", "zone_axis", "overlaps", "lineage", "element", "line", "name", "note", "notes"}
SENTENCES = {"group", "text", "unit", "verdict", "odds", "validation", "unavailable", "segment", "feature", "in mask", "neighbour"}
WORDS = NAMES | SENTENCES
# `#` lines that repeat a person's own words, as does what follows ", file: " or ", region: ": a file, a phase or a region may be called "scan 1,5".
# The app's own words in them (APP_WORDS) are checked all the same: a simulation's method line among the notes, the numbers behind a crystal's name.
OWN_WORDS = re.compile(r"# (?:file|object|notes?|phase|crystal|session|validation[^:]*|lineage)\b", re.I)
APP_WORDS = re.compile(r"\b(?:HRTEM|STEM|CBED|Dynamical|Two-beam CBED thickness) · .*?(?=; (?:beside|inset in) |$)|\b(?:simulated at|measured at|Both at|rotated) [-+\u2212]?\d.*|; k_max .*")
METHODS = "# methods: "
SCHEMA = "emsuite.methods/1"

# "0,5", "x=10,5, y" and "(0,1 nm)" but not "L2,3", "[1,1,0]", "(1,2)", "row 3,4,5" or "10.5,20": a comma between two groups of digits that stand
# alone, behind a bracket only with a unit after it.
COMMA = re.compile(r"(?<![\w.,\[({])[-+\u2212]?\d+,\d+(?:e[-+]?\d+)?(?![\w)\]}]|,\d|\.\d)|(?<=\()[-+\u2212]?\d+,\d+(?=\s*[^\W\d]|\s*[%°])", re.I)
# "1 204" with a thin space or an apostrophe, "1.204,5" and "1,204.5".
GROUPED = re.compile(r"\d[\u00a0\u202f\u2009'’]\d{3}(?!\d)|(?<![\w.,])\d{1,3}(?:\.\d{3})+,\d|(?<![\w.,])\d{1,3}(?:,\d{3})+\.\d")
MINUS = re.compile(r"\u2212\d")

METRES = {"pm": 1e-12, "å": 1e-10, "a": 1e-10, "nm": 1e-9, "µm": 1e-6, "μm": 1e-6, "um": 1e-6, "mm": 1e-3, "m": 1.0}


def number(text):
    """The number in a cell, or None. `nan` and `inf` are numbers; "1_000", which Python's `float` takes, is not."""
    if "_" in text or text != text.strip():
        return None
    try:
        return float(text)
    except ValueError:
        return None


def marks(text):
    """What in `text` a script reads wrongly: a decimal comma, a grouped number, a typographic minus."""
    for pattern, words in ((COMMA, "a decimal comma"), (GROUPED, "a grouped number"), (MINUS, "a typographic minus")):
        found = pattern.search(text)
        if found:
            yield f"{words} in {found.group(0)!r}"


def app_words(line):
    """What of a `#` line the app wrote itself."""
    if OWN_WORDS.match(line):
        return " ".join(found.group(0) for found in APP_WORDS.finditer(line))
    return re.split(r", (?:file|region): ", line)[0]


def check_description(text, where):
    """The faults of a PNG's Description: JSON with the image's notes, or a sentence (the HRTEM table's, a Kikuchi overlay's)."""
    if not text.startswith("{"):
        yield from (f"{where}: {fault} in its Description" for fault in marks(text))
        return
    try:
        stated = json.loads(text)
    except ValueError as error:
        yield f"{where}: its Description is no JSON ({error})"
        return
    # The words drawn on the picture, and what an FFT's PNG says of its transform.
    drawn = [mark.get("label") for mark in stated.get("marks") or []] + [(stated.get("scale_bar") or {}).get("label")] + list((stated.get("fft") or {}).values())
    for words in drawn:
        yield from (f"{where}: {fault} in {str(words)[:80]!r} of its Description" for fault in marks(str(words)))
    notes = stated.get("notes") or []
    for note in [notes] if isinstance(notes, str) else notes:
        yield from (f"{where}: {fault} in the note {str(note)[:80]!r}" for fault in marks(app_words(f"# notes: {note}")))


def check_record(text, where):
    """The faults of one methods record."""
    try:
        record = json.loads(text)
    except ValueError as error:
        yield f"{where}: the methods record is no JSON ({error})"
        return
    if not isinstance(record, dict) or record.get("schema") != SCHEMA:
        yield f"{where}: the methods record's schema is not {SCHEMA}"
        return
    for step in record.get("steps", []):
        for fault in marks(step.get("method", "")):
            yield f"{where}: method of {step.get('name')!r}: {fault}"
        for setting in step.get("settings", []):
            yield from check_quantity(setting, f"{where}: {step.get('name')!r}")
    for result in record.get("results", []):
        yield from check_quantity(result, f"{where}: results")


def check_quantity(quantity, where):
    value, units = quantity.get("value"), quantity.get("units")
    if isinstance(value, str):
        # A list of numbers is one text with their unit ("280.0, 320.0" eV).
        if units and any(number(part) is None for part in value.split(", ")):
            yield f"{where}: {quantity.get('name')!r} is the text {value!r} with the unit {units!r}"
        if re.fullmatch(r"[-+\u2212]?\d+,\d+", value):
            yield f"{where}: {quantity.get('name')!r} is a number written {value!r}"
    elif isinstance(value, float) and not math.isfinite(value):
        yield f"{where}: {quantity.get('name')!r} is {value}"


class Table:
    """One CSV: its `#` lines, its column names and its rows."""

    def __init__(self, name, data):
        self.faults = []
        self.head, self.columns, self.rows = [], [], []
        try:
            text = data.decode("utf-8")
        except UnicodeDecodeError as error:
            self.faults.append(f"{name}: not UTF-8 ({error})")
            return
        if text.startswith("\ufeff"):
            self.faults.append(f"{name}: begins with a byte-order mark")
            text = text[1:]
        if "\r" in text:
            self.faults.append(f"{name}: holds a carriage return")
        if not text.endswith("\n"):
            self.faults.append(f"{name}: the last line has no end")
        lines = text.split("\n")
        while lines and lines[0].startswith("#"):
            self.head.append(lines.pop(0))
        cells = [row for row in csv.reader(io.StringIO("\n".join(lines), newline="")) if row]
        if not cells:
            self.faults.append(f"{name}: no line with the column names")
            return
        self.columns, self.rows = cells[0], cells[1:]
        self.check(name)

    def check(self, name):
        for line in self.head:
            if line.startswith(METHODS):
                self.faults += check_record(line[len(METHODS):], name)
            else:
                self.faults += [f"{name}: {fault} in the line {line[:80]!r}" for fault in marks(app_words(line))]
        if any(not column.strip() for column in self.columns):
            self.faults.append(f"{name}: a column has no name")
        if all(number(column) is not None for column in self.columns):
            self.faults.append(f"{name}: the first line holds numbers, not column names")
        for at, row in enumerate(self.rows, 1):
            if len(row) != len(self.columns):
                self.faults.append(f"{name}: row {at} has {len(row)} cells for {len(self.columns)} columns")
                return
        seen = {}
        for column, cells in zip(self.columns, zip(*self.rows)):
            # The FFT room writes the file's unit and the shown one: with one unit they are one column twice, which misleads nobody.
            if seen.setdefault(column, cells) != cells:
                self.faults.append(f"{name}: two columns are named {column!r} and differ")
            self.check_column(name, column, [cell for cell in cells if cell])

    def check_column(self, name, column, cells):
        words = column.lower() in WORDS
        for cell in cells:
            # A validation sentence ends with the reader's notes, the file's own words.
            fault = None if column.lower() in NAMES else next(marks(cell.split("; reader note: ")[0]), None)
            if fault:
                self.faults.append(f"{name}: {fault} in the column {column!r}")
                return
        numbers = [cell for cell in cells if number(cell) is not None]
        if not words and numbers and len(numbers) != len(cells):
            odd = next(cell for cell in cells if number(cell) is None)
            self.faults.append(f"{name}: the column {column!r} holds numbers and {odd[:40]!r}")

    def values(self, wanted):
        """Every number of the column `wanted` (`*` is any) with its unit in words, or None."""
        for at, column in enumerate(self.columns):
            if wanted not in ("*", column):
                continue
            stated = re.search(r"\(([^)]*)\)\s*$|_(per_[^_]+|[^_]+)$", column)
            unit = (stated.group(1) or stated.group(2)).replace("per_", "1/") if stated else None
            beside = self.columns.index("unit") if "unit" in self.columns and column == "value" else None
            for row in self.rows:
                value = number(row[at])
                if value is not None and math.isfinite(value):
                    yield value, row[beside] if beside is not None else unit


def metres(unit):
    """A length unit as (metres, power): "nm" (1e-9, 1), "nm²" or "nm2" (1e-9, 2), "1/nm" or "nm⁻¹" (1e-9, -1); None for any other unit."""
    if not unit:
        return None
    # The one form that every spelling is brought to: a leading "/" or none, the unit, its exponent or none.
    text = unit.strip().lower().replace("⁻", "-").replace("¹", "1").replace("²", "2").replace("^", "")
    found = re.fullmatch(r"(1?/)?([a-zåµμ]+)(-?[12])?", text)
    if not found or found.group(2) not in METRES:
        return None
    return METRES[found.group(2)], int(found.group(3) or 1) * (-1 if found.group(1) else 1)


SHOWN = re.compile(r"([-+\u2212]?)(\d+)(?:[.,](\d+))?(?:\s*[×x·]\s*10\^?([-+\u2212⁻⁺]?[\d⁰¹²³⁴⁵⁶⁷⁸⁹]+)|e([-+]?\d+))?\s*(.*)", re.S | re.I)
RAISED = str.maketrans("⁰¹²³⁴⁵⁶⁷⁸⁹⁻⁺\u2212", "0123456789-+-")


def shown_number(text):
    """A text on screen as (value, the step of its last digit, its unit), or None without a number."""
    found = SHOWN.search(text)
    if not found:
        return None
    sign, whole, decimals, power, exponent, unit = found.groups()
    scale = 10.0 ** int((power or exponent or "0").translate(RAISED))
    value = float(f"{whole}.{decimals or 0}") * scale * (1 if sign in ("", "+") else -1)
    # "12300" is three digits as well as five: its zeros may be the rounding.
    step = 10.0 ** -len(decimals) if decimals else 10.0 ** (len(whole) - len(whole.rstrip("0")) if int(whole) else 0)
    return value, step * scale, unit.strip()


def finds(table, column, text):
    """Whether some row of `column` rounds to the text shown."""
    shown = shown_number(text)
    if shown is None:
        return False
    value, step, unit = shown
    here = metres(unit.split(" ")[0] if unit else None)
    for stored, stated in table.values(column):
        there = metres(stated)
        factor = 1.0
        if here and there:
            if here[1] != there[1]:
                continue
            factor = (there[0] / here[0]) ** here[1]
        if abs(stored * factor - value) <= step / 2 * (1 + 1e-6):
            return True
    return False


def png_texts(name, data, faults):
    """The text chunks of a PNG by keyword; a broken container adds its fault."""
    texts, at = {}, 8
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        faults.append(f"{name}: no PNG signature")
        return texts
    while at + 12 <= len(data):
        length, kind = struct.unpack(">I4s", data[at:at + 8])
        body, stored = data[at + 8:at + 8 + length], data[at + 8 + length:at + 12 + length]
        if len(stored) < 4 or zlib.crc32(kind + body) != struct.unpack(">I", stored)[0]:
            faults.append(f"{name}: the checksum of a {kind.decode('latin-1')} chunk is wrong")
            return texts
        try:
            if kind == b"tEXt":
                key, value = body.split(b"\0", 1)
                texts[key.decode("latin-1")] = value.decode("latin-1")
            elif kind == b"zTXt":
                key, value = body.split(b"\0", 1)
                texts[key.decode("latin-1")] = zlib.decompress(value[1:]).decode("latin-1")
            elif kind == b"iTXt":
                key, rest = body.split(b"\0", 1)
                value = rest[2:].split(b"\0", 2)[2]
                texts[key.decode("latin-1")] = (zlib.decompress(value) if rest[0] else value).decode("utf-8")
        except (ValueError, IndexError, zlib.error) as error:
            faults.append(f"{name}: a {kind.decode('latin-1')} chunk cannot be read ({error})")
        at += 12 + length
        if kind == b"IEND":
            return texts
    faults.append(f"{name}: ends before its last chunk")
    return texts


def holds(data, texts, wanted):
    """Whether `wanted` is anywhere in the file's bytes, in its text chunks or in a stream it packs (a PDF's)."""
    written = {wanted, wanted.replace('"', '""'), json.dumps(wanted)[1:-1], json.dumps(wanted, ensure_ascii=False)[1:-1], html.escape(wanted, quote=False),
               html.escape(wanted), html.escape(wanted).replace("&#x27;", "&apos;")}
    spellings = {word.encode("utf-8") for word in written} | {wanted.encode("utf-16-be")}
    if wanted.isascii() is False and all(ord(letter) < 256 for letter in wanted):
        spellings.add(wanted.encode("latin-1"))
    parts = [data] + [text.encode("utf-8") for text in texts]
    if data[:5] == b"%PDF-":
        for stream in re.finditer(rb"stream\r?\n(.*?)endstream", data, re.S):
            try:
                parts.append(zlib.decompressobj().decompress(stream.group(1)))
            except zlib.error:
                pass
    return any(spelling in part for spelling in spellings for part in parts)


def check(paths, absent=(), shown=()):
    """(faults, what was read, what was not checked) for `paths`; `shown` holds (file, column, text)."""
    faults, read, skipped, tables = [], [], [], {}
    names = {name for given in absent for name in (given, pathlib.PurePath(given).stem) if name}
    for path in paths:
        data, texts, name = path.read_bytes(), {}, path.name
        kind = path.suffix.lower()
        before = len(faults)
        if kind == ".csv":
            table = tables[name] = Table(name, data)
            faults += table.faults
            read.append(f"{name}: {len(table.rows)} rows of {len(table.columns)} columns")
        elif kind == ".xy":
            rows = data.decode("utf-8", "replace").removesuffix("\n").split("\n")
            if not rows or any(len(row.split(" ")) != 2 or any(number(cell) is None for cell in row.split(" ")) for row in rows):
                faults.append(f"{name}: not two numbers on every line")
            read.append(f"{name}: {len(rows)} lines")
        elif kind == ".png":
            texts = png_texts(name, data, faults)
            if "Description" in texts:
                faults += check_description(texts["Description"], name)
            if "emsuite.methods" in texts:
                faults += check_record(texts["emsuite.methods"], name)
            read.append(f"{name}: a picture with {len(texts)} texts")
        elif kind == ".json":
            try:
                record = json.loads(data)
                if isinstance(record, dict) and str(record.get("schema", "")).startswith("emsuite.methods/"):
                    faults += check_record(data.decode("utf-8"), name)
            except ValueError as error:
                faults.append(f"{name}: no JSON ({error})")
            read.append(f"{name}: JSON")
        else:
            skipped.append(name)
        for wanted in sorted(names):
            if wanted in name or holds(data, texts.values(), wanted):
                faults.append(f"{name}: holds the name {wanted!r}")
        if len(faults) > before and read and read[-1].startswith(name):
            read.pop()
    for file, column, text in shown:
        if file not in tables:
            faults.append(f"{file}: shown on screen, and no such table was given")
        elif column != "*" and column not in tables[file].columns:
            faults.append(f"{file}: no column {column!r}")
        elif not finds(tables[file], column, text):
            faults.append(f"{file}: no row of the column {column!r} is the {text!r} shown on screen")
    if not read and not faults:
        faults.append("no file that can be checked")
    return faults, read, skipped


def read_shown(path):
    for at, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not line or line.startswith("#"):
            continue
        cells = line.split("\t")
        if len(cells) != 3:
            raise SystemExit(f"{path}:{at}: not file, column and text with tabs between them")
        yield tuple(cells)


# MARK: - The self-test: each fault is planted once and must be found, and the good files must pass.

RECORD = {"schema": SCHEMA, "steps": [{"name": "s1 distance", "method": "distance between two points",
                                       "settings": [{"name": "object", "value": "ImageList.1"}, {"name": "x1", "value": 10.5, "units": "px"}]}],
          "results": [{"name": "s1 length", "value": 2.975, "units": "nm"}]}


PER = "q_per_A,areal_density_per_nm2,text\n0.4276512,12.34,ring at 0.25 nm\n"


def planted_png(record=RECORD, title="source 1", broken=False, description='{"notes": ["scan 1,5"]}'):
    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) ^ broken)
    text = b"emsuite.methods\0" + b"\1\0" + b"\0\0" + zlib.compress(json.dumps(record).encode())
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 0, 0, 0, 0)) + chunk(b"tEXt", b"Title\0" + title.encode())
            + chunk(b"iTXt", b"Description\0\0\0\0\0" + description.encode()) + chunk(b"iTXt", text) + chunk(b"IDAT", zlib.compress(b"\0\0")) + chunk(b"IEND", b""))


def self_test():
    table = ("# app particles, file: scan 1,5.dm4\n# threshold: 0.42, sigma 1.5 px, edges L2,3, zone (1,1,0), pixel (3,4), start 10.5,20.5\n# quantification, region: grain 1,5\n" + METHODS + json.dumps(RECORD)
             + "\nlabel,length_nm,area_nm2,phase,theta\n1,18.249,1204.5,\"Al, 3C\",nan\nA,-3.5e-02,7,2,\n")
    results = 'group,quantity,value,unit,text\nmarks,length,2.975e-08,m,\nmarks,note,,,"a, b"\n'
    good = {"t.csv": table, "r.csv": results, "p.xy": "10 0.5\n10.1 1e-05\n", "i.png": planted_png(), "k.png": planted_png(description="Kikuchi overlay of Ni; pattern enlarged 4x"),
            "w.csv": "# app overlay\n# notes: scan 1,5; HRTEM · Si [1 1 0] · 2.3 nm · Cs -0.01 mm\n# crystal: Al 1,5; k_max 1.5 per A\nname,counts\n1,5\nmatrix,7\n",
            "e.json": json.dumps({"schema": SCHEMA, "steps": [{"name": "Edge fit", "method": "MLLS", "settings": [
                {"name": "window_eV", "value": "280.0, 320.0", "units": "eV"}]}]}), "x.svg": "<title>A&amp;B</title>", "per.csv": PER, "q.csv": 'phase,d\n"5"" plate",1\n',
            "m.json": json.dumps(RECORD)}
    screen = [("t.csv", "length_nm", "18,2 nm"), ("t.csv", "length_nm", "182 Å"), ("t.csv", "length_nm", "\u22120.035 nm"), ("t.csv", "area_nm2", "1200 nm²"),
              ("r.csv", "value", "29.8 nm"), ("t.csv", "*", "length 0.0182 µm"), ("t.csv", "length_nm", "1.82 × 10¹ nm"),
              ("per.csv", "q_per_A", "0,42765 Å⁻¹"), ("per.csv", "q_per_A", "4.2765 nm⁻¹"), ("per.csv", "q_per_A", "4.277 1/nm"),
              ("per.csv", "areal_density_per_nm2", "12,3 /nm²"), ("per.csv", "areal_density_per_nm2", "0.123 Å⁻²")]

    def changed(name, old, new):
        assert old in good[name], (name, old)
        return {name: good[name].replace(old, new, 1)}

    other = json.loads(json.dumps(RECORD))
    other["steps"][0]["settings"][0]["units"] = "px"
    comma = json.loads(json.dumps(RECORD))
    comma["steps"][0]["method"] = "ring at 1,25 nm"
    bad = [
        ("a decimal comma in a cell", changed("t.csv", ",18.249,", ',"18,249",'), "decimal comma", {}),
        ("a decimal comma that is not quoted", changed("t.csv", ",18.249,", ",18,249,"), "cells for", {}),
        ("a decimal comma in a # line", changed("t.csv", "sigma 1.5", "sigma 1,5"), "decimal comma", {}),
        ("a decimal comma in a simulation's line", changed("t.csv", "# threshold:", "# simulation: Au [0 0 1], 10,5 nm\n# threshold:"), "decimal comma", {}),
        ("a decimal comma in a method line among the notes", changed("w.csv", "2.3 nm", "2,3 nm"), "decimal comma", {}),
        ("a decimal comma behind a crystal", changed("w.csv", "k_max 1.5", "k_max 1,5"), "decimal comma", {}),
        ("a decimal comma in a picture's note", {"i.png": planted_png(description='{"notes": ["x", "STEM · Si · 2,3 nm"]}')}, "decimal comma", {}),
        ("a decimal comma in a picture's sentence", {"i.png": planted_png(description="HRTEM table, defocus 61,33 nm")}, "decimal comma", {}),
        ("a decimal comma in a mark's label", {"i.png": planted_png(description='{"marks": [{"label": "12,5 nm"}]}')}, "'12,5'", {}),
        ("a decimal comma in the scale bar's label", {"i.png": planted_png(description='{"scale_bar": {"label": "0,5 nm"}}')}, "'0,5'", {}),
        ("a decimal comma in an FFT's words", {"i.png": planted_png(description='{"fft": {"step": "0,5 1/nm"}}')}, "'0,5'", {}),
        ("a decimal comma in a sentence", changed("per.csv", "ring at 0.25 nm", '"ring at 0,25 nm"'),
         "decimal comma", {}),
        ("a Description that is cut", {"i.png": planted_png(description='{"notes": [')}, "no JSON", {}),
        ("a grouped number", changed("t.csv", "1204.5", "1\u202f204.5"), "grouped", {}),
        ("a column of German thousands", {"n.csv": 'a,b\n"1.204,5",1\n"2.304,5",2\n'}, "grouped", {}),
        ("a column of US thousands", {"n.csv": 'a,b\n"1,204.5",1\n"2,304.5",2\n'}, "grouped", {}),
        ("a decimal comma before a comma", changed("t.csv", "# threshold:", "# start: x=10,5, y=20 (image pixels)\n# threshold:"), "'10,5'", {}),
        ("a decimal comma in brackets", changed("t.csv", "# threshold:", "# dq x: 0.1 1/nm per bin (0,1 nm⁻¹)\n# threshold:"), "'0,1'", {}),
        ("a decimal comma in a negative rotation", changed("w.csv", "scan 1,5; ", "beside Si110.dm4, rotated -12,5°; "), "'-12,5'", {}),
        ("a typographic minus", changed("t.csv", "-3.5e-02", "\u22123.5e-02"), "minus", {}),
        ("a word among numbers", changed("t.csv", "-3.5e-02", "none"), "holds numbers and 'none'", {}),
        ("a missing cell", changed("t.csv", ",1204.5,", ","), "cells for", {}),
        ("two columns of one name", changed("t.csv", "area_nm2", "length_nm"), "and differ", {}),
        ("no column names", {"n.csv": "1,2\n3,4\n"}, "not column names", {}),
        ("a byte-order mark", {"t.csv": "\ufeff" + table}, "byte-order", {}),
        ("a carriage return", {"t.csv": table.replace("\n", "\r\n")}, "carriage", {}),
        ("a last line without its end", {"t.csv": table[:-1]}, "no end", {}),
        ("a record that is cut", changed("t.csv", '"schema"', '"schema'), "no JSON", {}),
        ("a record of another schema", changed("m.json", SCHEMA, "emsuite.methods/9"), "schema", {}),
        ("a text in px", {"i.png": planted_png(other)}, "with the unit 'px'", {}),
        ("a decimal comma in a method", {"i.png": planted_png(comma)}, "decimal comma", {}),
        ("a broken picture", {"i.png": planted_png(broken=True)}, "checksum", {}),
        ("a picture cut short", {"i.png": planted_png()[:-12]}, "last chunk", {}),
        ("three numbers a line", changed("p.xy", "10 0.5", "10 0 5"), "two numbers", {}),
        ("a name in a table", {}, "holds the name 'scan 1,5'", {"absent": ["scan 1,5.dm4"]}),
        ("a name in a packed text", {}, "holds the name 'ImageList'", {"absent": ["ImageList.1"]}),
        ("a name escaped in a drawing", {}, "x.svg: holds the name 'A&B'", {"absent": ["A&B.dm4"]}),
        ("a name with a doubled quotation mark", {}, "holds the name '5\" plate'", {"absent": ['5" plate']}),
        ("a name of a file", {}, "holds the name 'm.json'", {"absent": ["m.json"]}),
        ("a number that is not in the table", {}, "shown on screen", {"shown": [("t.csv", "length_nm", "18.3 nm")]}),
        ("a number with the wrong prefix", {}, "shown on screen", {"shown": [("t.csv", "length_nm", "18.2 µm")]}),
        ("a length read as an area", {}, "shown on screen", {"shown": [("t.csv", "area_nm2", "1200 nm")]}),
        ("a length for a reciprocal one", {}, "shown on screen", {"shown": [("per.csv", "q_per_A", "0.42765 Å")]}),
        ("a table that was not given", {}, "no such table", {"shown": [("x.csv", "*", "1")]}),
        ("a column that is not there", {}, "no column", {"shown": [("t.csv", "width", "1")]}),
    ]

    def run(files, **options):
        with tempfile.TemporaryDirectory() as folder:
            paths = []
            for name, body in files.items():
                paths.append(pathlib.Path(folder, name))
                paths[-1].write_bytes(body if isinstance(body, bytes) else body.encode("utf-8"))
            return check(sorted(paths), **options)

    wrong = [f"good files: {fault}" for fault in run(good, shown=screen)[0]]
    wrong += [f"a name that is nowhere: {fault}" for fault in run(good, absent=["样品1.dm4", "β2"])[0]]
    wrong += [f"nothing to check: {result}" for result in [run({"a.pdf": "x"})[0]] if len(result) != 1]
    for what, change, words, options in bad:
        faults = run({**good, **change}, **options)[0]
        if not any(words in fault for fault in faults):
            wrong.append(f"{what}: not found ({faults})")
    for line in wrong:
        print("  FAIL ", line)
    print(f"check_exports self-test: {len(bad)} planted faults, {len(wrong)} wrong")
    return 1 if wrong else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("paths", nargs="*", type=pathlib.Path)
    parser.add_argument("--absent", action="append", default=[], metavar="NAME")
    parser.add_argument("--shown", type=pathlib.Path, metavar="TSV")
    parser.add_argument("--self-test", action="store_true")
    given = parser.parse_args()
    if given.self_test:
        return self_test()
    paths = []
    for path in given.paths:
        paths += sorted(p for p in path.rglob("*") if p.is_file() and not p.name.startswith(".")) if path.is_dir() else [path]
    if given.shown:
        paths = [path for path in paths if path.resolve() != given.shown.resolve()]
    faults, read, skipped = check(paths, given.absent, read_shown(given.shown) if given.shown else ())
    for line in read:
        print("  ok   ", line)
    for name in skipped:
        print("  not checked", name)
    for line in faults:
        print("  FAIL ", line)
    print(f"check_exports: {len(faults)} faults in {len(paths)} files")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main())
