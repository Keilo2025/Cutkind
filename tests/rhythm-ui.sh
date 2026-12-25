#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
source "$(dirname "$0")/qt-test-env.sh" "$1"
mkdir -p "$2"
out="$(mktemp -d "$2/run.XXXXXX")"
bash "$(dirname "$0")/rhythm-source.sh" "$out/source.mp4"
"$1" --ui-test "$out" rhythm
