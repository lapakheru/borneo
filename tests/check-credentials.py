"""Check text and shipped archives without printing credentials."""
from pathlib import Path
from zipfile import ZipFile
import re
import subprocess

root = Path(__file__).resolve().parents[1]
patterns = [rb"\b[0-9]{6,}:[A-Za-z0-9_-]{20,}\b", rb"BEGIN (?:[A-Z]+ )*PRIVATE KEY", rb"ipinfo\.io/[^\s]*\?token=[A-Za-z0-9]+"]

def check(name, data):
    if b"\0" not in data and any(re.search(pattern, data) for pattern in patterns):
        raise SystemExit(f"credential found in {name}")

for name in subprocess.check_output(["git", "ls-files", "-z"], cwd=root).decode().split("\0"):
    if not name or name == "tests/check-credentials.py":
        continue
    path = root / name
    if not path.is_file():
        continue
    if name.endswith(".zip"):
        with ZipFile(path) as archive:
            for member in archive.namelist():
                assert not member.endswith(("/ca.key", "/server.key", "/tc.key")), f"shared VPN key in {name}"
                check(f"{name}:{member}", archive.read(member))
    else:
        check(name, path.read_bytes())
with ZipFile(root / "menu/menu.zip") as archive:
    for member in ("menu/menu", "menu/addhost", "menu/fixcert"):
        expected = (root / member).read_bytes()
        assert expected and archive.read(member) == expected, f"shipped menu out of sync: {member}"

print("PASS: credential scan and shipped menu parity")
