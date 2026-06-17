#!/usr/bin/env bash
# Reproduces high deno run RSS when minimumDependencyAge is enabled, and a workaround.
# Measures peak RSS with GNU time and logs the size of the cached npm registry file.
#
# Usage: bash repro.sh [1|2|3|all]   (default: all)
#   1   -> CASE 1  ISSUE: minimumDependencyAge in deno.json
#   2   -> CASE 2  BASELINE: no minimumDependencyAge setting
#   3   -> CASE 3  WORKAROUND: age check at install, purge metadata, run without it
set -euo pipefail

export DENO_DIR="$PWD/.deno_cache"
REG="$DENO_DIR/npm/registry.npmjs.org/drizzle-orm/registry.json"
IMP='"imports": { "drizzle-orm": "npm:drizzle-orm@^0.45.1" }'

hr() { printf '\n========== %s ==========\n' "$1"; }

reg_size() {
  if [ -f "$REG" ]; then
    printf 'cached registry.json: %s bytes\n' "$(stat -c%s "$REG")"
  else
    printf 'cached registry.json: not present\n'
  fi
}

# measure [deno run flags...]: run main.ts under GNU time, log peak RSS
measure() {
  mkdir -p .repro_tmp
  printf '+ deno run -A %smain.ts\n' "${*:+$* }"
  /usr/bin/time -v deno run -A "$@" main.ts 1>.repro_tmp/out 2>.repro_tmp/time || true
  local kb mb
  kb="$(awk -F': ' '/Maximum resident set size/{print $2}' .repro_tmp/time)"
  mb=$(( kb / 1024 ))
  sed 's/^/  /' .repro_tmp/out
  printf 'peak RSS: %s MB\n' "$mb"
}

reset() { rm -rf "$DENO_DIR" deno.lock; printf '%s\n' "{ $1 }" > deno.json; }

env_info() {
  hr "deno version"
  deno --version

  hr "npm packument sizes for drizzle-orm"
  printf 'full packument (application/json):                 %s bytes\n' \
    "$(curl -s -H 'Accept: application/json' https://registry.npmjs.org/drizzle-orm | wc -c)"
  printf 'abbreviated packument (vnd.npm.install-v1+json):   %s bytes\n' \
    "$(curl -s -H 'Accept: application/vnd.npm.install-v1+json' https://registry.npmjs.org/drizzle-orm | wc -c)"
}

case_1() {
  hr "CASE 1  ISSUE: minimumDependencyAge in deno.json"
  reset "\"minimumDependencyAge\": \"P14D\", $IMP"
  deno install >/dev/null
  reg_size
  measure
}

case_2() {
  hr "CASE 2  BASELINE: no minimumDependencyAge setting"
  reset "$IMP"
  deno install >/dev/null
  reg_size
  measure
}

case_3() {
  hr "CASE 3  WORKAROUND: age check at install, purge metadata, run without it"
  reset "$IMP"
  echo "-- deno install --minimum-dependency-age=P14D"
  deno install --minimum-dependency-age=P14D >/dev/null
  reg_size
  echo "-- deno run BEFORE purge (cache still holds the full packument):"
  measure
  echo "-- purge cached registry metadata (keep package tarballs and deno.lock):"
  rm -f "$DENO_DIR"/npm/registry.npmjs.org/*/registry.json
  reg_size
  echo "-- deno run AFTER purge:"
  measure
  reg_size
}

case "${1:-all}" in
  1)   env_info; case_1 ;;
  2)   env_info; case_2 ;;
  3)   env_info; case_3 ;;
  all) env_info; case_1; case_2; case_3 ;;
  *)   echo "usage: bash repro.sh [1|2|3|all]" >&2; exit 2 ;;
esac
