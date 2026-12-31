#!/usr/bin/env bash
set -euo pipefail

# Usage: ./scripts/generate-release-notes.sh <version> [previous-tag]
# Outputs Markdown release notes to stdout.
#
# Resolution order:
#   1. Hand-written notes at docs/releases/v<version>.md (or <version>.md)
#   2. Auto-generated notes grouped from git commits since the previous tag
#      (fallback: latest 30 commits if no previous tag exists).

VERSION="${1:-}"
PREV_TAG="${2:-}"
if [[ -z "$VERSION" ]]; then
    echo "Usage: $0 <version> [previous-tag]" >&2
    exit 1
fi
VERSION="${VERSION#v}"
CURRENT_TAG="v${VERSION}"

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

# 1. Prefer curated release notes when present.
for candidate in \
    "$REPO_ROOT/docs/releases/v${VERSION}.md" \
    "$REPO_ROOT/docs/releases/${VERSION}.md"; do
    if [[ -s "$candidate" ]]; then
        cat "$candidate"
        exit 0
    fi
done

# 2. Resolve previous tag (skipping CURRENT_TAG itself).
if [[ -z "$PREV_TAG" ]]; then
    if git rev-parse -q --verify "refs/tags/${CURRENT_TAG}" >/dev/null 2>&1; then
        PREV_TAG="$(git tag --list 'v*' --merged "${CURRENT_TAG}^" --sort=-creatordate | grep -vxF "$CURRENT_TAG" | head -n 1 || true)"
    else
        PREV_TAG="$(git tag --list 'v*' --sort=-creatordate | grep -vxF "$CURRENT_TAG" | head -n 1 || true)"
    fi
fi

RANGE=""
if [[ -n "$PREV_TAG" ]]; then
    if git rev-parse -q --verify "refs/tags/${CURRENT_TAG}" >/dev/null 2>&1; then
        RANGE="${PREV_TAG}..${CURRENT_TAG}"
    else
        RANGE="${PREV_TAG}..HEAD"
    fi
fi

python3 - "$VERSION" "$CURRENT_TAG" "$PREV_TAG" "$RANGE" <<'PY'
import re
import subprocess
import sys

version, current_tag, prev_tag, git_range = sys.argv[1:5]
repo_url = "https://github.com/can-mrjin/Orim-Island"

cmd = ["git", "log", "--no-merges", "--pretty=format:%s"]
if git_range:
    cmd.append(git_range)
else:
    cmd.extend(["-n", "30"])

raw = subprocess.check_output(cmd, text=True, errors="replace")
subjects = [line.strip() for line in raw.splitlines() if line.strip()]

feat, fix, other = [], [], []
skip_re = re.compile(r"\[skip ci\]|^chore\(release\):", re.IGNORECASE)

for subject in subjects:
    if skip_re.search(subject):
        continue
    if re.match(r"^feat(\([^)]+\))?!?:", subject, re.IGNORECASE):
        feat.append(subject)
    elif re.match(r"^fix(\([^)]+\))?!?:", subject, re.IGNORECASE):
        fix.append(subject)
    else:
        other.append(subject)

lines = [f"## Orim Island v{version}", ""]

if feat:
    lines.append("### 新功能 / Features")
    lines.extend(f"- {item}" for item in feat)
    lines.append("")

if fix:
    lines.append("### 修复 / Fixes")
    lines.extend(f"- {item}" for item in fix)
    lines.append("")

if other:
    lines.append("### 其他变更 / Other Changes")
    lines.extend(f"- {item}" for item in other)
    lines.append("")

if not (feat or fix or other):
    lines.append("- Maintenance release / 常规维护更新。")
    lines.append("")

if prev_tag:
    lines.append(f"**Full Changelog**: {repo_url}/compare/{prev_tag}...{current_tag}")
else:
    lines.append(f"**Release**: {repo_url}/releases/tag/{current_tag}")

print("\n".join(lines))
PY
