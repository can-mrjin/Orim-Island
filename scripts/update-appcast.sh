#!/usr/bin/env bash
set -euo pipefail

# Usage: ./scripts/update-appcast.sh [--channel beta] [--ed-key-file <path|->] [--notes-file <path>] <version> <dmg-path>
# Example: ./scripts/update-appcast.sh 1.0.2 .build/Orim-Island.dmg
# Example: ./scripts/update-appcast.sh 1.0.3-beta.1 .build/Orim-Island.dmg
# Example: SPARKLE_ED_PRIVATE_KEY=... ./scripts/update-appcast.sh 1.0.2 .build/Orim-Island.dmg
#
# Produces / updates appcast.xml at the repo root. Signs the DMG with the
# private EdDSA key from `--ed-key-file`, the `SPARKLE_ED_PRIVATE_KEY` env var
# (passed via stdin so it never hits disk in CI), or the macOS Keychain (added
# by Sparkle's generate_keys tool during initial setup), and records the
# signature + size + pubDate on a new <item> entry. Prerelease versions
# (containing `-`) or `--channel beta` are tagged with
# `<sparkle:channel>beta</sparkle:channel>`.
#
# Assumptions:
#   - A prior `swift build -c release` has populated .build/artifacts so
#     Sparkle's sign_update binary is on disk.
#   - The DMG is uploaded to
#       https://github.com/can-mrjin/Orim-Island/releases/download/v<version>/Orim-Island.dmg
#     (the default asset URL from build-dmg.sh + `gh release create`).

CHANNEL=""
ED_KEY_FILE=""
NOTES_FILE=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --channel)
            CHANNEL="${2:-}"
            shift 2
            ;;
        --ed-key-file)
            ED_KEY_FILE="${2:-}"
            shift 2
            ;;
        --notes-file)
            NOTES_FILE="${2:-}"
            shift 2
            ;;
        *)
            break
            ;;
    esac
done

VERSION="${1:-}"
DMG_PATH="${2:-}"
if [[ -z "$VERSION" || -z "$DMG_PATH" ]]; then
    echo "Usage: $0 [--channel beta] [--ed-key-file <path|->] <version> <dmg-path>" >&2
    exit 1
fi
if [[ -z "$CHANNEL" && "$VERSION" == *-* ]]; then
    CHANNEL="beta"
fi
if [[ ! -f "$DMG_PATH" ]]; then
    echo "ERROR: DMG not found at $DMG_PATH" >&2
    exit 1
fi

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$REPO_ROOT/.build"
APPCAST="$REPO_ROOT/appcast.xml"
SIGN_UPDATE="$BUILD_DIR/artifacts/sparkle/Sparkle/bin/sign_update"

if [[ ! -x "$SIGN_UPDATE" ]]; then
    echo "ERROR: sign_update not at $SIGN_UPDATE — run 'swift build -c release' first." >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# Collect fields for the <enclosure> tag
# ---------------------------------------------------------------------------
DOWNLOAD_URL="https://github.com/can-mrjin/Orim-Island/releases/download/v${VERSION}/Orim-Island.dmg"
PUB_DATE="$(LC_TIME=en_US.UTF-8 date -u "+%a, %d %b %Y %H:%M:%S +0000")"
LENGTH="$(stat -f%z "$DMG_PATH")"
MIN_OS="14.0"

if [[ -n "$ED_KEY_FILE" ]]; then
    echo "==> Signing $DMG_PATH with Sparkle EdDSA key file"
    SIGN_OUTPUT="$("$SIGN_UPDATE" --ed-key-file "$ED_KEY_FILE" "$DMG_PATH")"
elif [[ -n "${SPARKLE_ED_PRIVATE_KEY:-}" ]]; then
    echo "==> Signing $DMG_PATH with Sparkle EdDSA key from SPARKLE_ED_PRIVATE_KEY"
    SIGN_OUTPUT="$(printf '%s\n' "$SPARKLE_ED_PRIVATE_KEY" | "$SIGN_UPDATE" --ed-key-file - "$DMG_PATH")"
else
    echo "==> Signing $DMG_PATH with Sparkle EdDSA key from Keychain"
    SIGN_OUTPUT="$("$SIGN_UPDATE" "$DMG_PATH")"
fi
# sign_update emits `sparkle:edSignature="..." length="..."` on success.
ED_SIG="$(printf '%s' "$SIGN_OUTPUT" | /usr/bin/perl -ne 'print $1 if /sparkle:edSignature="([^"]+)"/')"
if [[ -z "$ED_SIG" ]]; then
    echo "ERROR: could not parse EdDSA signature from sign_update output:" >&2
    echo "$SIGN_OUTPUT" >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# Build the new <item> block
# ---------------------------------------------------------------------------
CHANNEL_XML=""
if [[ -n "$CHANNEL" ]]; then
    CHANNEL_XML="
      <sparkle:channel>${CHANNEL}</sparkle:channel>"
fi

DESCRIPTION_XML=""
if [[ -n "$NOTES_FILE" && -s "$NOTES_FILE" ]]; then
    DESCRIPTION_HTML="$(python3 - "$NOTES_FILE" <<'PY'
import html
import re
import sys

def format_inline(text: str) -> str:
    escaped = html.escape(text, quote=False)
    escaped = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", escaped)
    escaped = re.sub(r"`([^`]+)`", r"<code>\1</code>", escaped)
    return escaped

out = []
in_list = False
with open(sys.argv[1], "r", encoding="utf-8", errors="replace") as f:
    for raw in f:
        line = raw.strip()
        if not line:
            if in_list:
                out.append("</ul>")
                in_list = False
            continue
        if line.startswith("### "):
            if in_list:
                out.append("</ul>")
                in_list = False
            out.append(f"<h3>{format_inline(line[4:])}</h3>")
        elif line.startswith("## "):
            if in_list:
                out.append("</ul>")
                in_list = False
            out.append(f"<h2>{format_inline(line[3:])}</h2>")
        elif line.startswith("- ") or line.startswith("* "):
            if not in_list:
                out.append("<ul>")
                in_list = True
            out.append(f"<li>{format_inline(line[2:])}</li>")
        else:
            if in_list:
                out.append("</ul>")
                in_list = False
            out.append(f"<p>{format_inline(line)}</p>")

if in_list:
    out.append("</ul>")

# Never break the enclosing CDATA section.
print("\n".join(out).replace("]]>", "]]]]><![CDATA[>"))
PY
)"
    if [[ -n "$DESCRIPTION_HTML" ]]; then
        DESCRIPTION_XML="
      <description><![CDATA[
${DESCRIPTION_HTML}
      ]]></description>"
    fi
fi

NEW_ITEM="    <item>
      <title>Version ${VERSION}</title>
      <link>https://github.com/can-mrjin/Orim-Island/releases/tag/v${VERSION}</link>
      <sparkle:version>${VERSION}</sparkle:version>
      <sparkle:shortVersionString>${VERSION}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>${MIN_OS}</sparkle:minimumSystemVersion>${CHANNEL_XML}
      <pubDate>${PUB_DATE}</pubDate>${DESCRIPTION_XML}
      <enclosure
        url=\"${DOWNLOAD_URL}\"
        sparkle:edSignature=\"${ED_SIG}\"
        length=\"${LENGTH}\"
        type=\"application/octet-stream\" />
    </item>"

# ---------------------------------------------------------------------------
# Fresh appcast vs existing — insert the new item at the top of <channel>
# ---------------------------------------------------------------------------
if [[ ! -f "$APPCAST" ]]; then
    echo "==> Creating new $APPCAST"
    cat > "$APPCAST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"
     xmlns:dc="http://purl.org/dc/elements/1.1/"
     version="2.0">
  <channel>
    <title>Orim Island</title>
    <link>https://raw.githubusercontent.com/can-mrjin/Orim-Island/main/appcast.xml</link>
    <description>Most recent Orim Island updates</description>
    <language>en</language>
${NEW_ITEM}
  </channel>
</rss>
EOF
else
    echo "==> Prepending version ${VERSION} to $APPCAST"
    # Reject if the same version is already in the feed.
    if /usr/bin/grep -Fq "<sparkle:version>${VERSION}</sparkle:version>" "$APPCAST"; then
        echo "ERROR: ${VERSION} is already in appcast.xml. Bump the version or edit by hand." >&2
        exit 1
    fi
    # Use perl for portable insertion before the first <item> (or before </channel>
    # if no items yet).
    /usr/bin/perl -i -pe '
        BEGIN { $done = 0; $item = shift @ARGV; }
        if (!$done && (/<item>/ || /<\/channel>/)) {
            print $item . "\n";
            $done = 1;
        }
    ' "$NEW_ITEM" "$APPCAST"
fi

echo "==> appcast.xml updated:"
echo "    version=${VERSION}"
echo "    length=${LENGTH}"
echo "    pubDate=${PUB_DATE}"
echo "    url=${DOWNLOAD_URL}"
