"""wrap.py wrap <folder> | unwrap <file>...  Wraps every Swift file whole in #if os(macOS), or takes the wrapper off again."""
import pathlib, sys

HEAD, TAIL = "#if os(macOS)\n", "#endif // os(macOS) whole file\n"
mode, args = sys.argv[1], sys.argv[2:]
files = sorted(pathlib.Path(args[0]).rglob("*.swift")) if mode == "wrap" else [pathlib.Path(a) for a in args]
done = 0
for f in files:
    s = f.read_text()
    wrapped = s.startswith(HEAD) and s.endswith(TAIL)
    if mode == "wrap" and not wrapped:
        f.write_text(HEAD + s + ("" if s.endswith("\n") else "\n") + TAIL)
        done += 1
    elif mode == "unwrap" and wrapped:
        f.write_text(s[len(HEAD):-len(TAIL)])
        done += 1
print(mode, done, "of", len(files))
