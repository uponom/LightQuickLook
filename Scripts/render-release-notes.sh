#!/bin/bash
set -euo pipefail

tag=${1:-}
if [[ ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    printf 'Expected a release tag in the form vMAJOR.MINOR.PATCH.\n' >&2
    exit 64
fi

root=$(cd "$(dirname "$0")/.." && pwd)
notes="$root/Docs/releases/$tag.md"
if [[ ! -s "$notes" ]] || ! awk -v heading="## What's new" '
    $0 == heading { section = 1; next }
    /^## / { section = 0 }
    section && /^- [^[:space:]]/ { has_change = 1 }
    END { exit !has_change }
' "$notes"; then
    printf "Missing release summary: Docs/releases/%s.md must contain a What's new section with at least one bullet.\n" "$tag" >&2
    exit 65
fi

cat "$notes"
printf '\n\n## Download and install\n\n'
printf '%s\n\n' 'Requires Apple Silicon and macOS 26 or later. The DMG is ad hoc signed and is not notarized by Apple.'
printf 'Download the DMG and the SHA-256 file below. Copy LightQuickLook to Applications, eject the DMG, and launch the installed copy. See the [installation and Gatekeeper instructions](https://github.com/uponom/LightQuickLook/tree/%s#install-the-prebuilt-application).\n' "$tag"
