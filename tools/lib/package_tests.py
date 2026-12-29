#!/usr/bin/env python3
"""The tests that need no app are on the list of `TEMPackageTests` in Package.swift, and nothing on it needs the app (#1419).

    tools/lib/package_tests.py [--self-test]

Those tests also run in the iPad Simulator (tools/lib/ipad-package-tests.sh). A plain `swift build` leaves test targets out, so without this check a
new test is forgotten, or a listed file starts to use the app, and nobody sees it before the next run on iPad.

A file of EMStudioTests stays off the list for one of these reasons, all of them read from the file itself:
  * it imports the app;
  * it needs what only macOS has (`MAC_ONLY`);
  * it imports a module of the suite that the target does not link;
  * it needs the app's bundle, or reads the app's sources or its project (a path that begins with `EMStudio`);
  * it uses a type of a test file that is off the list.
It reads text, it does not compile. Not seen: a type that is named only inside a string, a free function of a file that is off the list, a listed file
that reads `Bundle.main`, a line under `#if os(macOS) || os(iOS)`, and a call that iPadOS lacks beyond `MAC_ONLY`.
"""
import pathlib
import re
import shutil
import sys
import tempfile

TESTS = "EMStudioTests"
IMPORT = re.compile(r"^\s*(?:@\w+\s+)*(?:(?:public|package|internal|private|fileprivate)\s+)?import\s+(?:(?:class|struct|enum|protocol|func)\s+)?(\w+)", re.M)
OF_THE_SUITE = re.compile(r"(?:TEM|Shell|Formato|Imago|Diffracto|Spectro|Cubo|Simulato)[A-Z]\w*")
ANY_TYPE = re.compile(r"\b(?:class|struct|enum|protocol|actor|typealias)\s+(\w+)")
TOP_LEVEL_TYPE = re.compile(r"^(?:@\w+(?:\([^)\n]*\))?\s+)*(?:(?:final|nonisolated|public|package|internal)\s+)*(?:class|struct|enum|protocol|actor|typealias)\s+(\w+)", re.M)
MAC_ONLY = {"AppKit", "NSImage", "NSColor", "NSWorkspace", "Process", "XMLDocument"}
STRING = re.compile(r'"""[\s\S]*?"""|"(?:\\.|[^"\\\n])*"')
COMMENT = re.compile(r"//[^\n]*|/\*[\s\S]*?\*/")
NOT_ON_IPAD = re.compile(r"^\s*#if (?:canImport\((?:EMStudio|AppKit)\)|os\(macOS\))[^\n]*\n[\s\S]*?^\s*#(?=else|elseif|endif)", re.M)


def the_list(package):
    """The files and the linked modules of the target, as Package.swift names them."""
    start = package.index('name: "TEMPackageTests"')
    block = package[start:package.index("swiftSettings:", start)]
    head, _, files = block.partition("sources: [")
    if not files:
        raise SystemExit("package_tests: Package.swift has no `sources:` list for TEMPackageTests")
    modules = set(re.findall(r'\.product\(name: "(\w+)"', head)) | set(re.findall(r'"(TEM\w+)"', head))
    return re.findall(r'"([^"]+\.swift)"', files), modules


def problems(root):
    listed, modules = the_list((root / "Package.swift").read_text())
    text = {path.name: path.read_text() for path in sorted((root / TESTS).glob("*.swift"))}
    found = [f"{name} is on the list and not in {TESTS}/" for name in listed if name not in text]
    found += [f"{name} is on the list twice" for name in sorted(set(listed)) if listed.count(name) > 1]
    on = [name for name in text if name in set(listed)]
    off = [name for name in text if name not in set(listed)]

    # Strings go first: a path or an address in one holds `//`. Then what only a Mac or the app's own test target compiles.
    code = {name: NOT_ON_IPAD.sub("", COMMENT.sub(" ", STRING.sub('""', source))) for name, source in text.items()}
    words = {name: set(re.findall(r"\b[A-Za-z_]\w*", source)) for name, source in code.items()}
    types = {name: set(TOP_LEVEL_TYPE.findall(source)) for name, source in code.items()}
    own = {name: set(ANY_TYPE.findall(source)) for name, source in code.items()}   # a nested type hides one of the same name in another file

    def needs(name):
        """Why this file cannot run without the app, by itself; None if nothing in it says so."""
        imports = set(IMPORT.findall(code[name]))
        if "EMStudio" in imports:
            return "imports the app"
        mac = sorted(MAC_ONLY & words[name])
        if mac:
            return f"uses {mac[0]}, which iPadOS does not have"
        missing = sorted(m for m in imports if OF_THE_SUITE.fullmatch(m) and m not in modules)
        return f"imports {missing[0]}, which the target does not link" if missing else None

    def reads_the_sources(name):
        return any(re.match(r'"EMStudio(?:[/."]|$)', s) for s in STRING.findall(text[name]))

    def reads_the_app(name):
        return "Bundle.main" in code[name] or reads_the_sources(name)

    def uses(name, others):
        """The first type that `name` takes from one of `others`, with its file."""
        for other in others:
            taken = sorted((types[other] - own[name]) & words[name])
            if taken:
                return taken[0], other
        return None

    for name in on:
        reason = needs(name)
        helper = uses(name, off)
        if reason:
            found.append(f"{name} is on the list and {reason}")
        elif reads_the_sources(name):   # `Bundle.main` is no fault here: a listed file may look into the app's bundle first and go on without it
            found.append(f"{name} is on the list and reads the app's sources")
        elif helper:
            found.append(f"{name} is on the list and uses {helper[0]} of {helper[1]}, which is not")

    # Off the list for a reason of their own first; then, until nothing changes, the files that use one of those.
    excused = [name for name in off if needs(name) or reads_the_app(name)]
    rest = [name for name in off if name not in excused]
    while True:
        more = [name for name in rest if uses(name, excused)]
        if not more:
            break
        excused += more
        rest = [name for name in rest if name not in more]
    found += [f"{name} needs no app: put it on the list, so that it runs on iPad too" for name in rest]
    return found


def self_test():
    """Each planted fault is found, and the sound tree has none."""
    package = '''
    package.targets.append(.testTarget(
        name: "TEMPackageTests",
        dependencies: ["TEMCore", .product(name: "ImagoCore", package: "ImagoKit")],
        sources: ["ATests.swift", "Helper.swift"],
        swiftSettings: []))
    '''
    sound = {
        "ATests.swift": "import XCTest\nimport TEMCore\nimport ImagoCore\nfinal class ATests: XCTestCase { let h = Helper() }\n",
        "Helper.swift": "import Foundation\nstruct Helper {}\n",
        "AppTests.swift": "import XCTest\n@testable import EMStudio\nnonisolated final class AppTests: XCTestCase { static func squeezed() {} }\n",
        "UsesAppTests.swift": "import XCTest\nfinal class UsesAppTests: XCTestCase { let s = AppTests.squeezed() }\n",
        "SourceTests.swift": 'import XCTest\nfinal class SourceTests: XCTestCase { let p = "EMStudio/UI/ImageRoom.swift" }\n',
        "BundleTests.swift": "import XCTest\nfinal class BundleTests: XCTestCase { let b = Bundle.main }\n",
        "ViewTests.swift": "import XCTest\nimport ShellLayout\nfinal class ViewTests: XCTestCase {}\n",
        "MacTests.swift": "import XCTest\nfinal class MacTests: XCTestCase { let d = XMLDocument() }\n",
    }
    planted = {
        "": {},
        # What only a Mac compiles, and a nested type with the name of one in a file off the list, are no fault.
        "nothing": {"ATests.swift": "import XCTest\n#if os(macOS)\nimport AppKit\n#endif\nfinal class ATests: XCTestCase {\n    struct AppTests {}\n    let s = AppTests()\n}\n"},
        "NewTests.swift needs no app": {"NewTests.swift": "import XCTest\nimport TEMCore\nfinal class NewTests: XCTestCase {} // like AppTests\n"},
        "ATests.swift is on the list and imports the app": {"ATests.swift": "import XCTest\n@testable import EMStudio\nfinal class ATests: XCTestCase {}\n"},
        "ATests.swift is on the list and imports ShellLayout": {"ATests.swift": "import XCTest\nimport ShellLayout\nfinal class ATests: XCTestCase {}\n"},
        "ATests.swift is on the list and uses AppTests": {"ATests.swift": "import XCTest\nfinal class ATests: XCTestCase { let s = AppTests.squeezed() }\n"},
        "ATests.swift is on the list and uses XMLDocument": {"ATests.swift": "import XCTest\nfinal class ATests: XCTestCase { let d = XMLDocument() }\n"},
        "ATests.swift is on the list and reads the app's sources": {"ATests.swift": 'import XCTest\nfinal class ATests: XCTestCase { let p = "EMStudio/UI/A.swift" }\n'},
        "Helper.swift is on the list and not in": {"Helper.swift": None},
        "ATests.swift is on the list and uses UsesAppTests": {
            "ATests.swift": "import XCTest\nfinal class ATests: XCTestCase {\n#if canImport(EMStudio)\nlet s = AppTests.squeezed()\n#endif\nlet t = UsesAppTests()\n}\n"},
        # Two new files that only use each other excuse nobody.
        "PairHelper.swift needs no app": {"PairTests.swift": "import XCTest\nfinal class PairTests: XCTestCase { let h = PairHelper() }\n",
                                          "PairHelper.swift": "struct PairHelper { let t: PairTests? }\n"},
    }
    failed = 0
    for wanted, change in planted.items():
        root = pathlib.Path(tempfile.mkdtemp())
        try:
            (root / TESTS).mkdir()
            (root / "Package.swift").write_text(package)
            for name, source in {**sound, **change}.items():
                if source is not None:
                    (root / TESTS / name).write_text(source)
            found = problems(root)
        finally:
            shutil.rmtree(root)
        good = any(line.startswith(wanted) for line in found) if wanted not in ("", "nothing") else not found
        if not good:
            failed += 1
            print(f"self-test: wanted {wanted or 'nothing'!r}, found {found}")
    print(f"package_tests: {len(planted) - failed} of {len(planted)} self-tests passed")
    return 1 if failed else 0


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        sys.exit(self_test())
    lines = problems(pathlib.Path(__file__).resolve().parents[2])
    for line in lines:
        print(f"::error title=TEMPackageTests in Package.swift::{line}")
    print("package_tests: " + (f"{len(lines)} to mend" if lines else "the list matches the folder"))
    sys.exit(1 if lines else 0)
