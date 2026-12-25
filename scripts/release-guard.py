#!/usr/bin/env python3
"""Check local files or Git objects without echoing matching lines or values."""
import hashlib
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
os.chdir(ROOT)
LIST = "scripts/public-files.txt"
FILES = set(Path(LIST).read_text().splitlines())
IMAGES = {
    "docs/images/editor.jpg": {
        "sha256:08969d9d79b8c67c21cbf218bda653c355a72252657de83d55386a05ade94664",
        "sha256:b695c4d6a65b63382c61ae4c49286548362969fbc363b6afb9e6b54637fbc2a7",
    },
    "docs/images/camera-floating.jpg": {
        "sha256:7b9bae41ae6acc432c476036ac50d76cd82a7a2ef40a9675313c5b265354540d",
    },
    "docs/images/composition.jpg": {
        "sha256:9b0412ce0863f3fc8828768913e56d481e5c213cb7bedc0fdc2adab56fa598ee",
    },
    "docs/images/export.jpg": {
        "sha256:3fa7b496834d96fce3290e9655d531aa301d6aa1e6b873c1f03941fce12e18cf",
    },
    "docs/images/guide.jpg": {
        "sha256:f9860e1a742cbd02b58853e6d6cc8a102cb4218673ab36e9abb04492f4d693ff",
    },
    "docs/images/setup.jpg": {
        "sha256:0c9e411b4116a71b7fd67408af2934e27f4cbe6a181931618bd178be26d2447f",
    },
    "docs/images/subtitles.jpg": {
        "sha256:681d7a4c8c3491d47461339336ef045d9a7dc4c9582bd41fe3f74c34a59d0e58",
        "sha256:335b12bae47be6fe8c3f130b47ca7ce67fab9a09518c24dec89ba522fe02200e",
    },
    "docs/images/auto-frame-controls.jpg": {
        "sha256:b4e1e5d8acf37827a409967c8d5be174ec3aa0b0d64be8b42f38d81e012878b7",
    },
    "docs/images/window-circle.png": {
        "sha256:154fdcbba732c5f373aa76658a4907ed76380a147a5a613e0714b0cd71338750",
    },
    "docs/images/window-split.png": {
        "sha256:a767ad77949a29bcbdbfddf6dc076350ee94c5a5950d2c96ee9a1d59e4448fef",
    },
}
FIXED = {*IMAGES, "LICENSE", LIST, ".gitignore", "README.md", "Package.swift", "docs/PRODUCT-NOTES.md", "docs/RELEASE.md",
         "scripts/build-app.sh", "scripts/package.sh", "scripts/release-guard.py"}
SWIFT = re.compile(r"(?:Sources/(?:AutoFrameStudioApp|FrameCheck|FrameCore|FrameEngine)|Tests/(?:FrameCoreTests|FrameEngineTests))/[A-Za-z0-9_-]+\.swift")
RULES = {
    "local home path": rb"(?i)(?:/(?:Users|home)/[^/\s]+/|[a-z]:\\users\\)",
    "email address": rb"(?i)[\w.+-]{1,64}@(?!2x\.png\b)[\w.-]+\.[a-z]{2,}\b",
    "private key": rb"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----",
    "access token": rb"(?:gh[pousr]_|github_pat_|sk-(?:proj-)?|(?<![A-Za-z0-9])sk_(?:live_)?|xox[baprs]-|AKIA|ASIA|AIza|glpat-|npm_|rk_live_|SG\.)[A-Za-z0-9_\-]{16,}",
    "signed token": rb"eyJ[\w-]{8,}\.[\w-]{8,}\.[\w-]{8,}",
    "credential in URL": rb"(?i)\b[a-z][a-z0-9+.-]*://[^\s/@]+:[^\s/@]+@",
    "authorization header": rb"(?i)\b(?:bearer|basic)\s+[A-Za-z0-9._+/=-]{10,}",
    "credential assignment": rb"""(?i)\b[\w-]*(?:api[_-]?key|password|passwd|secret|access[_-]?key|token|private[_-]?key|credential)["']?\s*[:=]\s*(?:["'][^"'\r\n]{4,}["']|[A-Za-z0-9/+=_.-]{6,}(?=\s*(?:$|[,;#\r\n])))""",
    "opaque value": rb"""["'][A-Za-z0-9_+/=-]{48,}["']""",
}
patterns = [(label, re.compile(rule)) for label, rule in RULES.items()]

def check(ok, message):
    if not ok:
        raise SystemExit("Blocked: " + message)

def git(*args):
    return subprocess.check_output(["git", *args])

def scan(name, data):
    if name in IMAGES:
        check("sha256:" + hashlib.sha256(data).hexdigest() in IMAGES[name],
              name + " requires a new privacy review")
        return
    check(len(data) <= 512 * 1024 and b"\0" not in data, name + " is binary or oversized")
    try:
        data.decode("utf-8")
    except UnicodeError:
        raise SystemExit("Blocked: expected UTF-8 text")
    for label, pattern in patterns:
        hit = pattern.search(data)
        if hit:
            line = data.count(b"\n", 0, hit.start()) + 1
            raise SystemExit(f"Blocked: {label} in {name} at line {line}")

def sources(dest=None):
    # Validate exactly the bytes that will be copied. No Finder metadata or links.
    for name in sorted(FILES):
        path = Path(name)
        check(path.is_file() and path.resolve() == ROOT / path, "missing file or link: " + name)
        data = path.read_bytes()
        scan(name, data)
        if dest:
            out = dest / path
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_bytes(data)
            out.chmod(0o755 if path.suffix in (".sh", ".py") else 0o644)
    print(f"Checked {len(FILES)} release files")

def inspect_tree(tree, seen):
    for item in git("ls-tree", "-rz", tree).split(b"\0"):
        if not item:
            continue
        meta, name = item.split(b"\t", 1)
        mode, kind, oid = meta.split()
        check(name.decode() in FILES, "Git includes a path outside the public list")
        check(mode in (b"100644", b"100755") and kind == b"blob", "link or submodule")
        if oid not in seen:
            scan(name.decode(), git("cat-file", "blob", oid))
            seen.add(oid)

def push():
    seen = set()
    for entry in sys.stdin:
        local, oid, remote, _ = entry.split()
        if not oid.strip("0"):
            continue
        check(local.startswith(("refs/heads/", "refs/tags/")) and remote.startswith(("refs/heads/", "refs/tags/")),
              "private refs must stay local")
        if git("cat-file", "-t", oid).strip() == b"tag":
            scan("tag", git("cat-file", "tag", oid).split(b"\n\n", 1)[-1])
            check(git("for-each-ref", "--format=%(taggeremail)", local).strip().endswith(b"@users.noreply.github.com>"),
                  "use a GitHub no-reply tagger email")
        for commit in git("rev-list", oid + "^{commit}").splitlines():
            scan("commit message", git("show", "-s", "--format=%B", commit))
            for address in git("show", "-s", "--format=%ae%n%ce", commit).splitlines():
                check(address.endswith(b"@users.noreply.github.com"), "use a GitHub no-reply commit email")
            inspect_tree(commit, seen)
    print(f"Checked {len(seen)} outgoing Git blobs")

def main():
    check(FIXED <= FILES and all(SWIFT.fullmatch(f) for f in FILES - FIXED), "invalid release list")
    args = sys.argv[1:]
    if args == ["--staged"]:
        inspect_tree(git("write-tree").strip(), set())
    elif args == ["--push"]:
        push()
    elif args == ["--history"]:
        count = excluded = 0
        for item in git("rev-list", "--objects", "--all").splitlines():
            oid, _, name = item.partition(b" ")
            if git("cat-file", "-t", oid).strip() != b"blob":
                continue
            if not name.endswith((b".swift", b".md", b".sh", b".py", b".txt", b".gitignore")):
                excluded += 1
                continue
            scan("historical text", git("cat-file", "blob", oid))
            count += 1
        print(f"Checked {count} historical text blobs, excluded {excluded} other blobs")
    elif len(args) == 2 and args[0] == "--snapshot":
        dest = Path(args[1]).resolve()
        dest.mkdir(parents=True, exist_ok=False)
        sources(dest)
    elif not args:
        sources()
    else:
        raise SystemExit("Use --snapshot NEW_DIR, --history, --staged, --push, or no arguments")

if __name__ == "__main__":
    main()
