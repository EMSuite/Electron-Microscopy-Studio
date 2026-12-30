#!/usr/bin/env python3
"""The unit test classes a change needs, so that one pull request does not run the whole suite.

    python3 tools/lib/tests_for_change.py [base]        since the common ancestor with base (origin/integration), committed or not
    python3 tools/lib/tests_for_change.py --files F...  for these files instead
        --filter    one ready argument: `swift test $(...)`, or the class names for an app's test script
        --why       also why each class is named, on stderr
        --selftest  checks the rules below on a small made-up package

It prints one test class a line, or ALL, with the reason on stderr. ALL means: run the full suite. No line means that no unit test looks
at what changed. A changed file that no test looks at is named on stderr; so are the files that CONFIG's "nothing" leaves out by rule.

It reads words, it does not compile. A test class is named when
  - its own file changes;
  - it uses a name that a changed file declares: a type, or a function, property or case that no other file declares;
  - it uses a little-used file that does;
  - it reads the changed file (its name in quotes), or walks through all source files.
It names too many rather than too few, and it can still miss one. So the full suite runs on every joined tree and before an update.

The same file is in every repository. What differs is in tools/tests-for-change.json, which replaces any entry of CONFIG.
"""
import argparse, collections, json, os, re, subprocess, sys, tempfile

CONFIG = {
    "sources": ["Sources"],
    "tests": ["Tests"],
    # A change here is a change of everything the tests stand on.
    "everything": [r"^Package(@swift-[\d.]+)?\.swift$", r"(^|/)Package\.resolved$", r"\.xcodeproj/", r"\.xcconfig$"],
    # No unit test stands on these, unless it names the file with its extension.
    "nothing": [r"^\.github/", r"^\.git\w+$", r"^docs/", r"^[^/]*\.md$"],
    # [what changed, the classes that go with it], both regular expressions: ties that no name shows.
    "with": [],
    # The second step goes only through files that at most this many files use: through a common one it would name every test.
    "second_step": 15,
    # From this share of the classes on, the full suite.
    "all_from": 0.5,
    # What --filter prints: "swift" for `swift test`, "names" for the class names in one line.
    "filter": "swift",
}
TYPE = re.compile(r"\b(?:class|struct|enum|actor|protocol|typealias)\s+(?!func\b|var\b|let\b|subscript\b)([A-Za-z_]\w*)")
MEMBER = re.compile(r"\b(?:func|var|let|case)\s+`?([A-Za-z_]\w*)")
HELPER = re.compile(r"\b(?:func|static (?:let|var))\s+(?!test)([A-Za-z_]\w*)")
EXTENDS = re.compile(r"^\s*(?:[a-z@]\w*(?:\([^)]*\))?\s+)*extension\s+([\w.]+)", re.M)
XCTEST = re.compile(r"\bclass\s+(\w+)\s*:\s*[^{]*?\b(?:\w*TestCase|\w+Tests)\b")
WORD = re.compile(r"[A-Za-z_]\w*")
WALKS = re.compile(r"enumerator\(|contentsOfDirectory|subpathsOfDirectory|subpaths\(")


def matches(patterns, path): return any(re.search(p, path) for p in patterns)


class File:
    def __init__(self, path, text):
        self.path, self.text = path, text
        code = re.sub(r"//[^\n]*", "", text)
        self.words = set(WORD.findall(code))
        self.types = set(TYPE.findall(code))
        self.members = set(MEMBER.findall(code))
        self.helpers = {m for line in code.split("\n") if "private " not in line for m in HELPER.findall(line)}
        self.extends = {name.split(".")[-1] for name in EXTENDS.findall(code)} - self.types
        self.classes = XCTEST.findall(code)
        if "@Test" in code: self.classes += [t for t in TYPE.findall(code) if t.endswith(("Tests", "Suite"))]


def swift_files(folders, root):
    for folder in folders:
        for at, _, names in os.walk(os.path.join(root, folder)):
            for name in names:
                if name.endswith(".swift"):
                    full = os.path.join(at, name)
                    with open(full, encoding="utf-8", errors="replace") as f: yield File(os.path.relpath(full, root), f.read())


class Suite:
    def __init__(self, root, config, removed=()):
        """`removed`: files that the change removes or renames, as they were; they still say which names went away."""
        self.config = config
        in_tests = tuple(t + "/" for t in config["tests"])
        self.files = {f.path: f for f in swift_files(config["sources"] + config["tests"], root)}
        for f in removed:
            f.classes = []
            self.files.setdefault(f.path, f)
        self.tests = {p: f for p, f in self.files.items() if p.startswith(in_tests)}
        self.count = collections.Counter(m for f in self.files.values() for m in f.members | f.types)
        names = {c for f in self.tests.values() for c in f.classes}
        # An `extension SomeTests` in a file of its own belongs to the class.
        self.classes = {p: f.classes + [e for e in f.extends if e in names] for p, f in self.tests.items()}
        self.all, self.using = sorted(names), {}

    def users(self, path):
        """The files that use a type of `path`, a member no other file declares, or a rare member of a type it extends. Of a test class only
        its types and the helpers it does not keep private."""
        if path not in self.using:
            f = self.files[path]
            members = f.helpers if self.classes.get(path) else f.members
            own = f.types | {m for m in members if self.count[m] == 1 and len(m) > 3}
            rare = {m for m in f.members if self.count[m] <= 3}
            self.using[path] = {p for p, g in self.files.items() if p != path and
                                (not own.isdisjoint(g.words) or (not f.extends.isdisjoint(g.words) and not rare.isdisjoint(g.words)))}
        return self.using[path]

    def readers(self, path):
        """The files with the name of `path` in quotes, or, for data nobody names, the name of its folder."""
        stems = [os.path.splitext(os.path.basename(path))[0]]
        if not path.endswith(".swift"): stems += [d for d in reversed(path.split("/")[1:-1]) if d not in ("Fixtures", "Resources")]
        for stem in stems:
            quoted = re.compile(r'"[^"\n]*(?<![\w-])' + re.escape(stem) + r'(?![\w-])[^"\n]*"')
            found = {p for p, g in self.files.items() if p != path and stem in g.text and quoted.search(g.text)}
            if found: return found
        return set()

    def needed(self, changed):
        """({class: why}, None, [files no test looks at]), or (None, why everything, [])."""
        why, unseen, self.by_rule = {}, [], []
        for p in changed:
            if matches(self.config["everything"], p): return None, f"{p} is something every test stands on", []
        for p in changed:
            before, base, found = len(why), os.path.basename(p), set()
            def name(path, reason):
                for c in self.classes.get(path, []): found.add(c); why.setdefault(c, reason)
            def follow(path, how):
                for u in self.users(path):
                    name(u, f"uses {how}")
                    if not self.classes.get(u) and len(self.users(u)) <= self.config["second_step"]:
                        for t in self.users(u): name(t, f"uses {os.path.basename(u)}, which uses {how}")
            for what, classes in self.config["with"]:
                if re.search(what, p):
                    for c in self.all:
                        if re.search(classes, c): found.add(c); why.setdefault(c, f"goes with {base}")
            for part in p.split("/")[:-1]:  # a snapshot lies in a folder with its class's name
                if part in self.all: found.add(part); why.setdefault(part, f"compares with {base}")
            if p not in self.files and matches(self.config["nothing"], p):
                for t, g in self.tests.items():
                    if base in g.text and re.search(r'"[^"\n]*(?<![\w-])' + re.escape(base) + r'"', g.text): name(t, f"reads {base}")
                if not found: self.by_rule.append(p)
                continue
            name(p, "it changes")
            for r in self.readers(p):
                name(r, f"reads {base}")
                if p not in self.files and not self.classes.get(r): follow(r, f"{os.path.basename(r)}, which reads {base}")
            if p in self.files:
                follow(p, base)
                if p not in self.tests:
                    for t, g in self.tests.items():
                        if WALKS.search(g.text) and "#filePath" in g.text: name(t, "reads every source file"); found.difference_update(self.classes[t])
            if not found: unseen.append(p)
        if len(why) >= self.config["all_from"] * len(self.all) > 0: return None, f"{len(why)} of {len(self.all)} test classes use what changed", []
        return why, None, unseen


def git(root, *a): return subprocess.run(["git", "-C", root, *a], check=True, capture_output=True).stdout.decode("utf-8", "replace")


def selftest():
    files = {
        "Sources/Kit/Ring.swift": "public struct Ring { var radius = 1.0; func area() -> Double { 3 } }",
        "Sources/Kit/Disc.swift": "struct Disc { var ring: Ring }",
        "Sources/Kit/Alone.swift": "struct Alone {}",
        "Sources/Kit/Ring+Edge.swift": "extension Ring { func edgeLength() -> Double { 6 } }",
        "Tests/KitTests/RingTests.swift": "final class RingTests: XCTestCase { func testArea() { Ring().area(); read(\"docs/rings.md\") } }",
        "Tests/KitTests/EdgeTests.swift": "final class EdgeTests: XCTestCase { func testEdge() { Ring().edgeLength() } }",
        "Tests/KitTests/DiscTests.swift": "struct DiscTests { @Test func disc() { Disc() } }",
        "Tests/KitTests/Help.swift": "enum Help { static func pattern() { load(\"gold.json\") } }",
        "Tests/KitTests/GoldTests.swift": "final class GoldTests: XCTestCase { func testGold() { Help.pattern() } }",
        "Tests/KitTests/OtherTests.swift": "final class OtherTests: XCTestCase { func testOther() {} }",
    }
    cases = [("Sources/Kit/Ring.swift", {"RingTests", "EdgeTests", "DiscTests"}, []), ("Sources/Kit/Disc.swift", {"DiscTests"}, []),
             ("Sources/Kit/Ring+Edge.swift", {"EdgeTests"}, []), ("Tests/KitTests/Fixtures/gold.json", {"GoldTests"}, []),
             ("Tests/KitTests/OtherTests.swift", {"OtherTests"}, []), ("Sources/Kit/Alone.swift", set(), ["Sources/Kit/Alone.swift"]),
             ("docs/status.md", set(), []), ("docs/rings.md", {"RingTests"}, []), ("Package.swift", None, [])]
    bad = 0
    with tempfile.TemporaryDirectory() as root:
        for path, text in files.items():
            os.makedirs(os.path.dirname(os.path.join(root, path)), exist_ok=True)
            with open(os.path.join(root, path), "w") as f: f.write(text)
        for path, classes, unseen in cases:
            why, _, missed = Suite(root, {**CONFIG, "all_from": 0.9}).needed([path])
            if (None if why is None else set(why)) != classes or missed != unseen:
                bad += 1; print(f"selftest: {path} names {why and sorted(why)}, unseen {missed}; expected {classes and sorted(classes)}, {unseen}")
    print(f"tests_for_change selftest: {len(cases) - bad} of {len(cases)} as expected"); return 1 if bad else 0


def main():
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("base", nargs="?", default="origin/integration"); a.add_argument("--files", nargs="+")
    for flag in ("--filter", "--why", "--selftest"): a.add_argument(flag, action="store_true")
    a = a.parse_args()
    if a.selftest: return selftest()
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))  # this file's own checkout, wherever it is run from
    config, local = dict(CONFIG), os.path.join(root, "tools/tests-for-change.json")
    if os.path.exists(local):
        with open(local) as f: config.update(json.load(f))
    changed, removed = a.files, []
    if not changed:
        base = git(root, "merge-base", a.base, "HEAD").strip()
        listed = git(root, "diff", "-z", "--name-only", "--no-renames", base) + git(root, "ls-files", "-z", "--others", "--exclude-standard")
        changed = sorted(set(filter(None, listed.split("\0"))))
        folders = tuple(d + "/" for d in config["sources"] + config["tests"])
        removed = [File(p, git(root, "show", f"{base}:{p}")) for p in changed
                   if p.endswith(".swift") and p.startswith(folders) and not os.path.exists(os.path.join(root, p))]
    suite = Suite(root, config, removed)
    why, everything, unseen = suite.needed(changed)
    if everything:
        print(f"ALL: {everything}", file=sys.stderr)
        if not a.filter: print("ALL")
        elif config["filter"] == "names": print()
        return 0
    print(f"{len(why)} of {len(suite.all)} test classes for {len(changed)} changed files", file=sys.stderr)
    for p in unseen: print(f"  no test looks at {p}", file=sys.stderr)
    if suite.by_rule: print(f"  left out by rule: {', '.join(suite.by_rule)}", file=sys.stderr)
    if a.why:
        for c in sorted(why): print(f"  {c}: {why[c]}", file=sys.stderr)
    if not why: return 3 if a.filter else 0
    if not a.filter: print("\n".join(sorted(why)))
    elif config["filter"] == "names": print(" ".join(sorted(why)))
    else: print(f"--filter ({'|'.join(sorted(why))})/")
    return 0


if __name__ == "__main__": sys.exit(main())
