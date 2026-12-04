#!/usr/bin/env python3
"""Offline release metadata for the public binary repository (Python 3.9+).

Only version/build/minimumSystemVersion are read from the source build manifest.
The publisher must upload validate_bundle's explicit paths, never a directory glob.
SHA256 uses incremental update: https://docs.python.org/3.9/library/hashlib.html
"""

import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re
import stat
import subprocess
import sys
import sparkle_feed


ARCHITECTURES = ("arm64", "x86_64")
METADATA = ("SHA256SUMS", "update-manifest.json", "release-manifest.json", "RELEASE-NOTES.md", *sparkle_feed.FEEDS)
CHUNK_SIZE = 1024 * 1024
MAX_INT = 2**63 - 1
NUMBER = r"(?:0|[1-9][0-9]*)"
VERSION = NUMBER + r"\." + NUMBER + r"\." + NUMBER


def _require(condition, message):
    if not condition:
        raise ValueError(message)


def _keys(value, names):
    _require(isinstance(value, dict) and set(value) == set(names), "Unexpected manifest fields")


def _identity(version, build, minimum):
    _require(isinstance(version, str) and re.fullmatch(VERSION, version), "Invalid version")
    _require(all(int(part) <= MAX_INT for part in version.split(".")), "Version out of range")
    _require(type(build) is int and 0 < build <= MAX_INT, "Invalid build")
    _require(isinstance(minimum, str) and re.fullmatch(NUMBER + r"\." + NUMBER +
             r"(?:\." + NUMBER + r")?", minimum), "Invalid minimumSystemVersion")
    _require(all(int(part) <= MAX_INT for part in minimum.split(".")), "System version out of range")


def _urls(repo, version, build):
    _require(isinstance(repo, str) and re.fullmatch(
        r"[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?/[A-Za-z0-9][A-Za-z0-9_.-]*", repo),
        "Invalid repository; expected OWNER/REPO")
    root = "https://github.com/{}/releases".format(repo)
    tag = "v{}".format(version)
    return root + "/tag/" + tag, root + "/download/" + tag + "/"


def _files(output):
    _require(not output.is_symlink() and output.is_dir(), "Output must be a real directory")
    paths = list(output.iterdir())
    _require(all(stat.S_ISREG(path.lstat().st_mode) for path in paths),
             "Bundle contains a symlink or non-regular file")
    return {path.name for path in paths}


def _names(version):
    return ["FlowQuota-{}-{}.dmg".format(version, arch) for arch in ARCHITECTURES]


def _asset(path):
    digest = hashlib.sha256()
    size = 0
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(CHUNK_SIZE), b""):
            size += len(chunk)
            digest.update(chunk)
    _require(0 < size <= 2 * 1024**3, "DMG size outside client limits")
    return {"file": path.name, "size": size, "sha256": digest.hexdigest()}


def _read_json(path):
    def unique_object(pairs):
        result = {}
        for key, value in pairs:
            _require(key not in result, "Duplicate JSON field")
            result[key] = value
        return result

    value = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique_object)
    _require(isinstance(value, dict), "Manifest must be a JSON object")
    return value


def _write_json(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def _checksums(assets):
    return "".join("{}  {}\n".format(asset["sha256"], asset["file"]) for asset in assets)


def _notes(version, build, minimum):
    return "# {version}\n\n## 更新摘要\n\n- 更新流量采样统计与阈值通知。\n\nmacOS {minimum}+，ad-hoc 签名，尚未完成 Apple 公证。\n".format(version=version, minimum=minimum)


def _validate_notes(notes, version):
    _require(isinstance(notes, str) and 0 < len(notes.encode("utf-8")) <= 65536,
             "Invalid release notes size")
    _require(notes.splitlines()[0] == "# " + version and "\0" not in notes,
             "Release notes must start with the public three-part version")
    _require(not re.search(r"/(?:Users|private|var/folders)/|file://|(?i:token|password|secret)\s*[=:]", notes),
             "Release notes contain private paths or credentials")
    return notes


def prepare_bundle(output, source_manifest, repo, version, build, source_commit, notes_path=None):
    """Generate six public metadata files beside two existing DMGs, then validate.

    Raises ValueError/OSError for invalid inputs; signs using the local Keychain,
    verifies using the committed public key; does not build or upload anything.
    Source identity must match the explicit release arguments. Other source fields
    are intentionally never copied. Only the explicit source_commit is recorded for tag verification.
    """
    _require(isinstance(source_commit, str) and re.fullmatch(r"[0-9a-f]{40}", source_commit),
             "Invalid source commit")
    output = Path(output)
    source = _read_json(Path(source_manifest))
    minimum = source.get("minimumSystemVersion")
    _identity(version, build, minimum)
    _require(source.get("version") == version and type(source.get("build")) is int
             and source["build"] == build, "Source version/build mismatch")
    release_url, download_root = _urls(repo, version, build)
    names = _names(version)
    present = _files(output)
    _require(set(names) <= present <= set(names + list(METADATA)),
             "Missing DMG or unexpected bundle file")
    assets = [_asset(output / name) for name in names]
    packages = {
        "macos/" + arch: {"format": "dmg", "fileName": asset["file"],
                          "url": download_root + asset["file"],
                          "size": asset["size"], "sha256": asset["sha256"]}
        for arch, asset in zip(ARCHITECTURES, assets)
    }
    manifest = {
        "schemaVersion": 2, "product": "flow-quota", "channel": "stable",
        "version": version, "build": build, "minimumSystemVersion": minimum,
        "releaseNotesURL": release_url, "downloadURL": release_url,
        "publishedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "packages": packages,
    }
    notes = _validate_notes(Path(notes_path).read_text(encoding="utf-8") if notes_path else _notes(version, build, minimum), version)
    notes_digest = hashlib.sha256(notes.encode("utf-8")).hexdigest()
    release = {"notesSHA256": notes_digest, "version": version, "build": build, "releaseURL": release_url,
               "minimumSystemVersion": minimum, "assets": assets,
               "signing": "ad-hoc", "notarized": False, "sourceCommit": source_commit}
    _write_json(output / "update-manifest.json", manifest)
    _write_json(output / "release-manifest.json", release)
    (output / "SHA256SUMS").write_text(_checksums(assets), encoding="utf-8")
    (output / "RELEASE-NOTES.md").write_text(notes, encoding="utf-8")
    sparkle_feed.prepare(output, manifest)
    return validate_bundle(output, repo)


def validate_bundle(output, repo):
    """Return (schema-2 update dict, eight explicit Path objects) for a valid bundle.

    Raises ValueError/OSError on failure. All paths are regular files from a fixed
    allowlist; callers must keep the directory unchanged between validation/upload.
    This checks offline metadata integrity, not DMG architecture or code signing.
    """
    output = Path(output)
    present = _files(output)
    _require("update-manifest.json" in present, "Missing update-manifest.json")
    manifest = _read_json(output / "update-manifest.json")
    _keys(manifest, ("schemaVersion", "product", "channel", "version", "build",
                     "minimumSystemVersion", "releaseNotesURL", "downloadURL",
                     "publishedAt", "packages"))
    version, build, minimum = (manifest[key] for key in ("version", "build", "minimumSystemVersion"))
    _identity(version, build, minimum)
    release_url, download_root = _urls(repo, version, build)
    names = _names(version)
    _require(present == set(names + list(METADATA)), "Missing or unexpected bundle files")
    _require(type(manifest["schemaVersion"]) is int and manifest["schemaVersion"] == 2
             and manifest["product"] == "flow-quota" and manifest["channel"] == "stable",
             "Unsupported update schema/product/channel")
    _require(manifest["releaseNotesURL"] == release_url and manifest["downloadURL"] == release_url,
             "Release URL must match repository and build tag")
    published = manifest["publishedAt"]
    _require(isinstance(published, str), "Invalid publication timestamp")
    _require(datetime.strptime(published, "%Y-%m-%dT%H:%M:%SZ").strftime(
        "%Y-%m-%dT%H:%M:%SZ") == published, "Invalid publication timestamp")
    packages = manifest["packages"]
    _keys(packages, ["macos/" + arch for arch in ARCHITECTURES])
    assets = []
    for arch, name in zip(ARCHITECTURES, names):
        package = packages["macos/" + arch]
        _keys(package, ("format", "fileName", "url", "size", "sha256"))
        _require(package["format"] == "dmg" and package["fileName"] == name
                 and package["url"] == download_root + name, "Invalid package path/URL/architecture")
        _require(type(package["size"]) is int and package["size"] > 0, "Invalid package size")
        _require(isinstance(package["sha256"], str) and
                 re.fullmatch(r"[0-9a-f]{64}", package["sha256"]), "Invalid SHA-256 digest")
        asset = _asset(output / name)
        _require(package["size"] == asset["size"] and package["sha256"] == asset["sha256"],
                 "DMG size/digest mismatch")
        assets.append(asset)
    release = _read_json(output / "release-manifest.json")
    _keys(release, ("version", "build", "releaseURL", "minimumSystemVersion", "assets",
                    "signing", "notarized", "sourceCommit", "notesSHA256"))
    source_commit = release["sourceCommit"]
    _require(isinstance(source_commit, str) and re.fullmatch(r"[0-9a-f]{40}", source_commit),
             "Invalid source commit")
    _require(type(release["build"]) is int and release["notarized"] is False,
             "Invalid release build/notarization")
    _require(isinstance(release["assets"], list) and len(release["assets"]) == 2,
             "Expected two release assets")
    for asset in release["assets"]:
        _keys(asset, ("file", "size", "sha256"))
        _require(type(asset["size"]) is int, "Invalid release asset size")
    notes = _validate_notes((output / "RELEASE-NOTES.md").read_text(encoding="utf-8"), version)
    _require(release == {"notesSHA256": hashlib.sha256(notes.encode("utf-8")).hexdigest(), "version": version, "build": build, "releaseURL": release_url,
                        "minimumSystemVersion": minimum, "assets": assets,
                        "signing": "ad-hoc", "notarized": False, "sourceCommit": source_commit},
             "Release manifest mismatch")
    _require((output / "SHA256SUMS").read_text(encoding="utf-8") == _checksums(assets),
             "SHA256SUMS mismatch")
    sparkle_feed.validate(output, manifest)
    return manifest, [output / name for name in names + list(METADATA)]


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for command in ("prepare", "validate"):
        child = commands.add_parser(command)
        child.add_argument("--output", required=True, type=Path)
        child.add_argument("--repo", required=True)
        if command == "prepare":
            child.add_argument("--source-manifest", required=True, type=Path)
            child.add_argument("--source-commit", required=True)
            child.add_argument("--notes", required=True, type=Path)
            child.add_argument("--version", required=True)
            child.add_argument("--build", required=True)
    args = parser.parse_args(argv)
    try:
        if args.command == "prepare":
            _require(re.fullmatch(r"[1-9][0-9]*", args.build), "Invalid build")
            manifest, assets = prepare_bundle(args.output, args.source_manifest, args.repo,
                                              args.version, int(args.build), args.source_commit, args.notes)
        else:
            manifest, assets = validate_bundle(args.output, args.repo)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        parser.exit(1, "release bundle: {}\n".format(error))
    print("Validated v{}: {} assets".format(manifest["version"], len(assets)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
