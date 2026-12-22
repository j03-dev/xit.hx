#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR/.."

STEEL_HOME_DIR="$(mktemp -d /tmp/xit.hx-steel-home.XXXXXX)"
trap 'rm -rf "$STEEL_HOME_DIR"' EXIT
mkdir -p "$STEEL_HOME_DIR/cogs"
ln -s "$SCRIPT_DIR" "$STEEL_HOME_DIR/cogs/tests"
mkdir -p "$STEEL_HOME_DIR/cogs/xit"
ln -s "$SCRIPT_DIR/../xit.scm" "$STEEL_HOME_DIR/cogs/xit/xit.scm"
ln -s "$SCRIPT_DIR/../xit-core.scm" "$STEEL_HOME_DIR/cogs/xit/xit-core.scm"
mkdir -p "$STEEL_HOME_DIR/cogs/xit/xit"
cp -R "$SCRIPT_DIR/../xit/." "$STEEL_HOME_DIR/cogs/xit/xit/"
ln -s "$SCRIPT_DIR/fixtures/xit/import-smoke.scm" \
  "$STEEL_HOME_DIR/cogs/xit/xit/import-smoke.scm"

# Give the stdin regression readable input to detect accidental inheritance,
# and inherit prompt-enabled Git config to prove git-exec forces it off.
GIT_TERMINAL_PROMPT=1 STEEL_HOME="$STEEL_HOME_DIR" steel tests/run.scm \
  <<< 'xit test runner input'
