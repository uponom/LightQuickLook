#!/bin/zsh
set -euo pipefail

exec "${0:A:h}/switch-quicklook.sh" development "$@"
