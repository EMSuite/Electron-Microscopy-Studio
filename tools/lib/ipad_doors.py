#!/usr/bin/env python3
"""Holds docs/ipad-doors.tsv to the code: every place where the app's folder differs between the Mac and the iPad has a row, and no row is left over.

    tools/lib/ipad_doors.py [--print | --self-test]

EMStudio/ is one folder for both apps. Where the two differ, an `#if` on the system says so, and the table says what the iPad does there:
`mac` (the Mac's alone, the iPad has no such thing), `stand-in` (does nothing yet, or less; the last column names the work that replaces it) or
`real` (works there in its own way). A place is a file and a name: the declaration an `#if` holds, or the one it stands in; `*` is a file the iPad app
compiles nothing of; a name with several such `#if`s in its file has their number behind it (`body ×2`). `--print` lists the places the code
has. Exits 1 with one line for each difference. The website build's parts (`#if SPARKLE`) have no row: they differ between the two Mac apps.

It also refuses an import of a framework iPadOS lacks (`MAC_ONLY`) and a type of AppKit (`MAC_TYPES`) outside a branch the Mac alone compiles, in the
folders the iPad app compiles: the Mac builds such a file, since `import SwiftUI` brings AppKit there, and nothing before an iPad build would say so.
"""
import collections
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
TABLE = "docs/ipad-doors.tsv"
FOLDERS = ("EMStudio", "EMStudioPad")   # what the EMStudioPad target compiles
MAC_ONLY = {"AppKit", "ApplicationServices", "Carbon", "Cocoa", "CoreServices", "IOBluetooth", "OSAKit", "Quartz", "QuickLookUI", "ScreenCaptureKit",
            "ScriptingBridge", "ServiceManagement", "Sparkle"}
IMPORT = re.compile(r"^(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|package|internal|fileprivate|private)\s+)?import\s+"
                    r"(?:(?:class|struct|enum|protocol|func|var|let|typealias)\s+)?(\w+)")
MAC_BRANCH = {"os(macOS)", "canImport(AppKit)", "canImport(Cocoa)", "!os(iOS)", "!canImport(UIKit)", "SPARKLE"}   # SPARKLE: set in the Mac's target alone
PAD_BRANCH = {"os(iOS)", "canImport(UIKit)", "!os(macOS)", "!canImport(AppKit)"}
MAC_TYPES = re.compile(r"\b(NS(?:Alert|App|Application|BezierPath|Button|Color|Cursor|Document|DocumentController|DraggingInfo|Event|Font|GraphicsContext|HostingController|"
                       r"HostingView|Image|Menu|MenuItem|OpenPanel|Panel|Pasteboard|PasteboardItem|SavePanel|Screen|ScrollView|Sound|TableView|TextField|TextView|"
                       r"View|ViewRepresentable|Window|WindowController|Workspace))\b")
STRING = re.compile(r'"(?:\\.|[^"\\])*"')
KINDS = {"mac", "stand-in", "real"}
SYSTEM = re.compile(r"\b(?:os\(|canImport\((?:AppKit|UIKit|Cocoa)\)|targetEnvironment\()")
WORDS = r"(?:(?:@\w+(?:\([^)]*\))?|public|package|internal|fileprivate|private(?:\(set\))?|nonisolated(?:\(unsafe\))?|static|final|override|mutating|weak|lazy|indirect)\s+)*"
DECLARED = re.compile(r"^( *)" + WORDS + r"(func|var|let|struct|class|enum|protocol|typealias|extension|actor|(?=init\b))\s*([\w.]+)")


def places(source):
    """The names `source` has a platform `#if` for, in order, each with the number of its `#if`s if they are several; `["*"]` when the iPad app compiles nothing of it."""
    names, open_blocks, enclosing = [], [], []   # a block: [is about the system, its names, a line of code in it, its indent]
    outside, whole = False, None
    for line in source.split("\n"):
        text = line.strip()
        if not text or text.startswith("//"):
            continue
        if word := re.match(r"\s*#(if|elseif|else|endif)\b(.*)", line):
            if word[1] == "if":
                system = bool(SYSTEM.search(word[2]))
                if system and not open_blocks and whole is None:
                    whole = word[2].strip()
                elif system and not open_blocks:
                    whole = ""
                open_blocks.append([system, [], False, len(line) - len(line.lstrip())])
            elif word[1] == "elseif" and SYSTEM.search(word[2]):
                open_blocks[-1][0] = True
            elif word[1] == "endif":
                system, held, code, indent = open_blocks.pop()
                if system and code:
                    inside = [(name, kind) for depth, name, kind in enclosing if depth < indent]
                    in_body = inside and inside[-1][1] in ("func", "var", "")   # what a body declares is its own
                    names += dict.fromkeys(held) if held and not in_body else [inside[-1][0]] if inside else ["(top)"]
            elif len(open_blocks) == 1:
                whole = ""
            continue
        in_system = [block for block in open_blocks if block[0]]
        outside = outside or not in_system
        if in_system and not text.startswith("import "):
            for block in in_system:
                block[2] = True
        if found := DECLARED.match(line):
            depth, kind, name = len(found[1]), found[2], found[3]
            enclosing = [entry for entry in enclosing if entry[0] < depth]
            if in_system and depth <= in_system[-1][3] + 4 and kind != "extension" and (depth == in_system[-1][3] or [entry[::2] for entry in enclosing[-1:]] == [(depth - 4, "extension")]):
                in_system[-1][1].append(name)
            enclosing.append((depth, name, kind))
    if whole == "os(macOS)" and not outside:
        return ["*"]
    return [name if count == 1 else f"{name} ×{count}" for name, count in collections.Counter(names).items()]


def bare_mac(source):
    """(line, name) of each import of a framework iPadOS lacks, and of each type of AppKit, that the iPad app would compile."""
    branches = []   # of each open `#if`: [the Mac alone compiles this branch, the Mac alone compiles what an #else holds]
    for number, line in enumerate(source.split("\n"), 1):
        text = line.split("//")[0].strip()
        if word := re.match(r"#(if|elseif|else|endif)\b(.*)", text):
            condition = word[2].strip()
            parts = [] if "||" in condition else [part.strip() for part in condition.split("&&")]
            if word[1] == "if":
                branches.append([any(part in MAC_BRANCH for part in parts), condition in PAD_BRANCH])
            elif word[1] == "elseif":
                branches[-1] = [branches[-1][1] or any(part in MAC_BRANCH for part in parts), branches[-1][1] or condition in PAD_BRANCH]
            elif word[1] == "else":
                branches[-1][0] = branches[-1][1]
            else:
                branches.pop()
        elif not any(mac for mac, _ in branches):
            if (found := IMPORT.match(text)):
                if found[1] in MAC_ONLY:
                    yield number, found[1]
            else:
                yield from ((number, name) for name in dict.fromkeys(MAC_TYPES.findall(STRING.sub('""', line).split("//")[0])))


def rows(text):
    """(file, name, kind, why, replaced by) of each row; the first line is the header."""
    return [line.split("\t") for line in text.rstrip("\n").split("\n")[1:]]


def differences(sources, table):
    """What is wrong between {path: source} and the table, a sentence each."""
    here = {(path, name) for path, source in sources.items() for name in places(source)}
    listed = set()
    for row in rows(table):
        if len(row) != 5 or not all(cell.strip() for cell in row):
            yield f"{TABLE}: a row needs five filled columns: {row}"
            continue
        path, name, kind, _, after = row
        if (path, name) in listed:
            yield f"{TABLE}: {path} {name} is there twice"
        listed.add((path, name))
        if kind not in KINDS:
            yield f"{TABLE}: {path} {name}: {kind} is none of {', '.join(sorted(KINDS))}"
        if kind == "stand-in" and after == "-":
            yield f"{TABLE}: {path} {name} is a stand-in, so its last column names what replaces it"
    for path, name in sorted(here - listed):
        yield f"{path}: {name} differs between the Mac and the iPad and has no row in {TABLE}"
    for path, name in sorted(listed - here):
        yield f"{TABLE}: {path} {name} is listed, but the code has no such place"


def self_test():
    mac = "import A\n"
    cases = {
        "a whole Mac file": ("// a\n#if os(macOS)\nimport AppKit\nfinal class A {}\n#endif\n", ["*"]),
        "a Mac file with a line outside": ("import B\n#if os(macOS)\nfinal class A {}\n#endif\n", ["A"]),
        "an import alone": ("#if os(macOS)\nimport AppKit\n#endif\nstruct A {}\n", []),
        "two branches": ("#if os(macOS)\ntypealias A = B\n#else\nstruct A {\n    var b = 1\n}\n#endif\n", ["A"]),
        "in a function": ("enum A {\n    static func b() {\n        #if os(macOS)\n        c()\n        #endif\n    }\n}\n", ["b"]),
        "a local in a function": ("var a: Int {\n    #if os(macOS)\n    let b = 1\n    return b\n    #else\n    return 0\n    #endif\n}\n", ["a"]),
        "in an initialiser": ("class A {\n    let b = 1\n    private init(c: Int) {\n        #if os(macOS)\n        d = c\n        #endif\n    }\n}\n", ["init"]),
        "in an extension": ("#if !os(macOS)\nextension View {\n    func a() {}\n    nonisolated static var b: Int { 1 }\n}\n#endif\n", ["a", "b"]),
        "another condition": ("#if DEBUG\nlet a = 1\n#endif\n", []),
        "two in one name": ("struct A {\n    var body: B {\n        #if os(macOS)\n        c()\n        #endif\n        d()\n        #if os(iOS)\n        e()\n        #endif\n    }\n}\n", ["body ×2"]),
        "the system in an #elseif": ("#if DEBUG\nlet a = 1\n#elseif os(macOS)\nlet a = 2\n#endif\n", ["a"]),
        "an attribute": ("#if os(iOS)\n@MainActor enum A {}\n#endif\n", ["A"]),
    }
    wrong = [f"{what}: {places(source)}, not {wanted}" for what, (source, wanted) in cases.items() if places(source) != wanted]
    imports = {
        "a bare import": ("import AppKit\nimport Foundation\n", [(1, "AppKit")]),
        "a bare import with an attribute": ("@preconcurrency import AppKit\n", [(1, "AppKit")]),
        "one name of it": ("import class AppKit.NSSound\n", [(1, "AppKit")]),
        "under another condition": ("#if DEBUG\nimport AppKit\n#endif\n", [(2, "AppKit")]),
        "in the iPad's branch": ("#if os(macOS)\nimport A\n#else\nimport AppKit\n#endif\n", [(4, "AppKit")]),
        "after the Mac's branch": ("#if os(macOS)\nimport A\n#endif\nimport Cocoa\n", [(4, "Cocoa")]),
        "for either system": ("#if os(macOS) || os(iOS)\nimport AppKit\n#endif\n", [(2, "AppKit")]),
        "in the Mac's branch": ("#if os(macOS)\nimport AppKit\n#else\nimport UIKit\n#endif\n", []),
        "in the iPad's #else": ("#if !os(macOS)\nimport UIKit\n#else\nimport AppKit\n#endif\n", []),
        "the website build's": ("#if SPARKLE\nimport Sparkle\n#endif\n", []),
        "a comment and a longer name": ("// import AppKit\nimport AppKitten\n", []),
        "a type SwiftUI brings along": ("import SwiftUI\nfunc a() { NSSound.beep() }\n", [(2, "NSSound")]),
        "that type in the Mac's branch": ("#if os(macOS)\nfunc a() { NSSound.beep() }\n#endif\n", []),
        "that type in words": ("/// `NSAlert` asks\nlet a = \"NSAlert\"   // not NSAlert\nlet b: NSString\n", []),
    }
    wrong += [f"{what}: {list(bare_mac(source))}, not {wanted}" for what, (source, wanted) in imports.items() if list(bare_mac(source)) != wanted]
    head = "file\tplace\ton iPad\twhy\treplaced by\n"
    code = {"a.swift": cases["in a function"][0], "b.swift": mac}
    for what, table, count in [("a true table", head + "a.swift\tb\tstand-in\tx\t2.1b\n", 0), ("a missing row", head.rstrip("\n"), 1),
                               ("a row too many", head + "a.swift\tb\treal\tx\t-\nb.swift\tc\tmac\tx\t-\n", 1),
                               ("a stand-in for ever", head + "a.swift\tb\tstand-in\tx\t-\n", 1), ("a kind of its own", head + "a.swift\tb\tnone\tx\t-\n", 1)]:
        found = list(differences(code, table))
        if len(found) != count:
            wrong.append(f"{what}: {found}")
    return wrong


def main(argument=None):
    if argument == "--self-test":
        problems = self_test()
    else:
        sources = {str(path.relative_to(ROOT)): path.read_text(encoding="utf-8") for path in sorted((ROOT / "EMStudio").rglob("*.swift"))}
        if argument == "--print":
            print("\n".join(f"{path}\t{name}" for path, source in sources.items() for name in places(source)))
            return 0
        problems = list(differences(sources, (ROOT / TABLE).read_text(encoding="utf-8")))
        problems += [f"{path.relative_to(ROOT)}:{number}: {name} outside `#if os(macOS)`; iPadOS has no {name}: go through EMStudio/App/Doors"
                     for folder in FOLDERS for path in sorted((ROOT / folder).rglob("*.swift"))
                     for number, name in bare_mac(path.read_text(encoding="utf-8"))]
    print("\n".join(problems) or "ok")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:2]))
