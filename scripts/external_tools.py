#!/usr/bin/env python3
"""Obtain pinned external test tools without adding their source to this repository."""
import argparse
import hashlib
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import zipfile

from sw_common import ROOT, dispatch_wsl

RIPES_VERSION = "2.3.1"
RELEASE = "https://github.com/mortbopet/Ripes/releases/download/v" + RIPES_VERSION + "/"
RIPES = {
    "windows": ("Ripes-v2.3.1-win-x86_64.zip",
                "610f7753685064a905e113475c648412157e5ec4d361348f5fedc389f843c9af",
                "6138864c16e122a1024099ffdec6fac34ccdb81cd97be0ceb450027b93bf8eb6"),
    "linux": ("Ripes-v2.3.1-linux-x86_64.AppImage",
              "cda993447e3415e82630c00bc777caf7dd1c57acb84c42e5cb32184a5e722ccb",
              "ab64d57fc53be9908278808e996cc33b788f7c4ee1dc08d6f76902f214fb6116"),
    "mac": ("Ripes-v2.3.1-mac-universal2.zip",
            "17028445e74666360f3db6f6bded52187e52a0dcffce4e1f1b20bb59db84f81a",
            "6a308f2124a39d5baf9532a229dece6d917e7258c6cb585006be43f48e0f9506"),
}


def sha256(path):
    result = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(chunk)
    return result.hexdigest()


def download(url, destination, expected):
    """Verify before replacing the cache, including when reusing a previous download."""
    destination = Path(destination)
    destination.parent.mkdir(parents=True, exist_ok=True)
    if destination.is_file() and sha256(destination) == expected:
        return destination
    with tempfile.TemporaryDirectory(dir=destination.parent) as directory:
        temporary = Path(directory) / "download"
        print(f"Downloading {url.rsplit('/', 1)[-1]}", flush=True)
        request = urllib.request.Request(url, headers={"User-Agent": "riscv-verification"})
        with urllib.request.urlopen(request, timeout=120) as source, temporary.open("wb") as target:
            shutil.copyfileobj(source, target)
        if sha256(temporary) != expected:
            raise ValueError("download checksum does not match the pinned release")
        temporary.replace(destination)
    return destination


def host_kind():
    if os.name == "nt" or "microsoft" in platform.release().lower():
        return "windows"
    if sys.platform == "darwin":
        return "mac"
    if sys.platform.startswith("linux") and platform.machine().lower() in ("x86_64", "amd64"):
        return "linux"
    raise ValueError("no pinned Ripes release for this platform; use a supported host")


def compatible(path, kind):
    return Path(path).is_file() and sha256(path) == RIPES[kind][2]


def find_ripes(kind, cache):
    override = os.environ.get("RIPES_BIN")
    if override:
        path = Path(override)
        if not compatible(path, kind):
            raise ValueError("RIPES_BIN must point to the pinned Ripes 2.3.1 executable")
        return path.resolve()
    candidates = [Path(value) for name in ("Ripes", "ripes", "Ripes.exe") if (value := shutil.which(name))]
    candidates += list(Path(cache).rglob("Ripes.exe")) + list(Path(cache).rglob("Ripes"))
    if kind == "windows":
        candidates += [ROOT / ".tools/ripes-win/Ripes.exe"]
        if os.name != "nt" and shutil.which("where.exe"):
            found = subprocess.run(["where.exe", "Ripes.exe"], capture_output=True, text=True, timeout=10)
            for value in found.stdout.splitlines():
                converted = subprocess.run(["wslpath", "-a", value.strip()], capture_output=True, text=True, timeout=10)
                if converted.returncode == 0 and converted.stdout.strip():
                    candidates.append(Path(converted.stdout.strip()))
    elif kind == "mac":
        for parent in (Path("/Applications"), Path.home() / "Applications"):
            candidates += list(parent.glob("*Ripes*.app/Contents/MacOS/Ripes"))
    for path in candidates:
        if compatible(path, kind):
            return path.resolve()
    return None


def ensure_ripes(cache=None):
    kind = host_kind()
    cache = Path(cache or ROOT / "build/tools/ripes")
    existing = find_ripes(kind, cache)
    if existing:
        print(f"Using verified Ripes {RIPES_VERSION}: {existing}", flush=True)
        return existing
    name, archive_hash, _ = RIPES[kind]
    archive = download(RELEASE + name, cache / name, archive_hash)
    # Extract only into a fresh directory; publish the complete tool directory afterward.
    with tempfile.TemporaryDirectory(dir=cache) as directory:
        temporary = Path(directory)
        extracted = temporary / "release"
        extracted.mkdir()
        if kind == "linux":
            archive.chmod(0o755)
            subprocess.run([str(archive.resolve()), "--appimage-extract"], cwd=extracted,
                           check=True, capture_output=True, timeout=120)
        else:
            with zipfile.ZipFile(archive) as source:
                for member in source.infolist():
                    path = Path(member.filename)
                    if path.is_absolute() or ".." in path.parts or "\\" in member.filename or ":" in member.filename:
                        raise ValueError("unsafe path in release archive")
                if kind == "mac":
                    # ditto preserves the app bundle's executable permissions and framework links.
                    subprocess.run(["ditto", "-x", "-k", str(archive.resolve()), str(extracted)], check=True, timeout=120)
                else:
                    source.extractall(extracted)
        executable = next((path for path in extracted.rglob("Ripes.exe" if kind == "windows" else "Ripes")
                           if compatible(path, kind)), None)
        if executable is None:
            raise ValueError("verified release does not contain the expected Ripes executable")
        # A unique final directory avoids replacing or deleting another running installation.
        final = cache / ("installed-" + temporary.name)
        relative = executable.relative_to(extracted)
        extracted.replace(final)
    return final / relative


def official_location():
    original = ROOT / "third_party/riscv-tests"
    return original if (original / ".git").exists() else ROOT / "build/tools/riscv-tests"


def ensure_official(spec):
    directory = official_location()
    if (directory / ".git").exists():
        return directory
    directory.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=directory.parent) as temporary:
        checkout = Path(temporary) / "checkout"
        for argv in (["git", "clone", "--quiet", "--no-checkout", spec["url"], str(checkout)],
                     ["git", "-C", str(checkout), "checkout", "--quiet", "--detach", spec["commit"]],
                     ["git", "-C", str(checkout), "submodule", "update", "--init", "--recursive"]):
            subprocess.run(argv, check=True, capture_output=True, text=True, timeout=180)
        if subprocess.check_output(["git", "-C", str(checkout / "env"), "rev-parse", "HEAD"], text=True).strip() != spec["env_commit"]:
            raise ValueError("downloaded official environment has the wrong revision")
        checkout.replace(directory)
    return directory


def main():
    dispatched = dispatch_wsl(Path(__file__).resolve())
    if dispatched is not None:
        return dispatched
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ripes", action="store_true")
    parser.add_argument("--official", action="store_true")
    args = parser.parse_args()
    if not (args.ripes or args.official):
        parser.error("select --official and/or --ripes")
    try:
        if args.ripes:
            print(ensure_ripes())
        if args.official:
            import json
            from regress import check_upstream
            manifest = json.loads((ROOT / "docs/test_manifest.json").read_text())
            print(ensure_official(manifest["upstream"]))
            check_upstream(manifest)
        return 0
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"ERROR external tools: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
