#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION_FILE="$ROOT/macos/Configuration/version.env"
REPO="leon-wenhao/flow-quota"
OUTPUT_DIR=""
PUBLISH=false
ACTIVATE=false
VERSION="$(awk -F= '$1 == "FLOW_QUOTA_VERSION" { print $2 }' "$VERSION_FILE")"
BUILD="$(awk -F= '$1 == "FLOW_QUOTA_BUILD" { print $2 }' "$VERSION_FILE")"

usage() {
    cat <<'USAGE'
Usage: scripts/release-macos.sh [options]

Build two macOS DMGs and an audited release bundle. Source and DMGs share the public project repository.
  --output-dir PATH        New local output directory
  --publish                Publish the same bundle to GitHub and Gitee
  --activate-manifest      Activate both update sources after anonymous verification
  --repo OWNER/REPO        Must be leon-wenhao/flow-quota

Set versions with scripts/set-version.sh before building.
Resume publication without rebuilding:
  python3 scripts/publish_dual.py --bundle PATH --activate-manifest
USAGE
}
while (($#)); do
    case "$1" in
        --output-dir) OUTPUT_DIR="${2:?missing PATH}"; shift 2 ;;
        --publish) PUBLISH=true; shift ;;
        --activate-manifest) ACTIVATE=true; shift ;;
        --repo) REPO="${2:?missing OWNER/REPO}"; shift 2 ;;
        --help|-h) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done
[[ "$REPO" == "leon-wenhao/flow-quota" ]] || {
    echo "Only the public source repository leon-wenhao/flow-quota is permitted." >&2; exit 2;
}
if $ACTIVATE && ! $PUBLISH; then
    echo "--activate-manifest requires --publish." >&2; exit 2
fi
[[ -z "$(git -C "$ROOT" status --porcelain)" ]] || {
    echo "Commit reviewed source changes before building a release bundle." >&2; exit 1;
}
# Freeze every build input at the recorded commit. A second editor can now keep
# working in the original checkout without changing either architecture's source.
ORIGINAL_ROOT="$ROOT"
SOURCE_COMMIT="$(git -C "$ROOT" rev-parse HEAD)"
SOURCE_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/flow-quota-release.XXXXXX")"
trap 'rm -rf "$SOURCE_ROOT"' EXIT
git -C "$ROOT" archive --format=tar "$SOURCE_COMMIT" | tar -xf - -C "$SOURCE_ROOT"
ROOT="$SOURCE_ROOT"
VERSION_FILE="$ROOT/macos/Configuration/version.env"
VERSION="$(awk -F= '$1 == "FLOW_QUOTA_VERSION" { print $2 }' "$VERSION_FILE")"
BUILD="$(awk -F= '$1 == "FLOW_QUOTA_BUILD" { print $2 }' "$VERSION_FILE")"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$BUILD" =~ ^[1-9][0-9]*$ ]] || {
    echo "Invalid canonical version/build." >&2; exit 2;
}
[[ -f "$ROOT/docs/releases/$VERSION.md" ]] || {
    echo "Add reviewed release notes at docs/releases/$VERSION.md before building." >&2; exit 1;
}
mkdir -p "$ROOT/.artifacts"
# Only verified dependency/tool caches are shared; sources and build outputs are isolated.
for cache in sparkle-tools swiftpm; do
    if [[ -d "$ORIGINAL_ROOT/.artifacts/$cache" ]]; then
        ln -s "$ORIGINAL_ROOT/.artifacts/$cache" "$ROOT/.artifacts/$cache"
    fi
done
# Test the immutable candidate before contacting either publisher or signing a DMG.
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
gate_status=0
/usr/bin/python3 "$ROOT/scripts/quality.py" release || gate_status=$?
report="$ORIGINAL_ROOT/.artifacts/quality/release-$SOURCE_COMMIT"
mkdir -p "$report"
for file in release.json python.log swift.log; do
    if [[ -f "$ROOT/.artifacts/quality/$file" ]]; then
        cp "$ROOT/.artifacts/quality/$file" "$report/"
    fi
done
echo "Release checks: $report"
if ((gate_status)); then exit "$gate_status"; fi
if $PUBLISH; then
    command -v gh >/dev/null || { echo "Install gh and authenticate first." >&2; exit 1; }
    gh auth status --hostname github.com >/dev/null
    /usr/bin/python3 - "$ORIGINAL_ROOT/scripts" "$REPO" <<'PY_CHECK'
import sys
sys.path.insert(0, sys.argv[1])
from public_repository import check_repositories
from gitee_api import GiteeAPI, credential
check_repositories(sys.argv[2])
GiteeAPI(credential()).preflight()
PY_CHECK
fi
INFO="$ROOT/macos/Configuration/Info.plist"
[[ "$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$INFO")" == "$VERSION" &&
   "$(/usr/bin/plutil -extract CFBundleVersion raw "$INFO")" == "$BUILD" ]] || {
    echo "Info.plist mismatch; run scripts/set-version.sh first." >&2; exit 1;
}
/usr/bin/python3 - "$ROOT/update-manifest.json" "$VERSION" "$BUILD" <<'PY'
import json, sys
with open(sys.argv[1]) as source:
    manifest = json.load(source)
if (manifest['version'], manifest['build']) != (sys.argv[2], int(sys.argv[3])):
    raise SystemExit('Source manifest mismatch; run scripts/set-version.sh first.')
PY
[[ -n "$OUTPUT_DIR" ]] || OUTPUT_DIR="$ORIGINAL_ROOT/.artifacts/releases/FlowQuota-$VERSION-build-$BUILD"
[[ "$OUTPUT_DIR" = /* ]] || OUTPUT_DIR="$ORIGINAL_ROOT/$OUTPUT_DIR"
[[ ! -e "$OUTPUT_DIR" ]] || { echo "Output already exists; choose a new directory." >&2; exit 1; }
"$ROOT/scripts/sparkle-tools.sh" >/dev/null
mkdir -p "$OUTPUT_DIR"
"$ROOT/scripts/build-macos.sh" --release --arm64 --dmg-output "$OUTPUT_DIR/FlowQuota-$VERSION-arm64.dmg"
"$ROOT/scripts/build-macos.sh" --release --x64 --dmg-output "$OUTPUT_DIR/FlowQuota-$VERSION-x86_64.dmg"
/usr/bin/python3 "$ROOT/scripts/release_bundle.py" prepare --output "$OUTPUT_DIR" \
    --source-manifest "$ROOT/update-manifest.json" --repo "$REPO" --version "$VERSION" --build "$BUILD" \
    --source-commit "$SOURCE_COMMIT" --notes "$ROOT/docs/releases/$VERSION.md"
if $PUBLISH; then
    ARGS=(--bundle "$OUTPUT_DIR" --repo "$REPO")
    if $ACTIVATE; then ARGS+=(--activate-manifest); fi
    /usr/bin/python3 "$ORIGINAL_ROOT/scripts/publish_dual.py" "${ARGS[@]}"
fi
printf 'Release bundle prepared: %s\n' "$OUTPUT_DIR"
