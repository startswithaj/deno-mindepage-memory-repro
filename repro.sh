#!/usr/bin/env bash
# Reproduces high deno run RSS when minimumDependencyAge is enabled, and a workaround.
# Measures peak RSS with GNU time and logs the size of the cached npm registry file.
set -euo pipefail

export DENO_DIR="$PWD/.deno_cache"
REG="$DENO_DIR/npm/registry.npmjs.org/drizzle-orm/registry.json"
IMP='"imports": { "drizzle-orm": "npm:drizzle-orm@^0.45.1" }'
declare -A PEAK

hr() { printf '\n========== %s ==========\n' "$1"; }

reg_size() {
  if [ -f "$REG" ]; then
    printf 'cached registry.json: %s bytes\n' "$(stat -c%s "$REG")"
  else
    printf 'cached registry.json: not present\n'
  fi
}

# measure <key> [deno run flags...]: run main.ts under GNU time, log peak RSS
measure() {
  local key="$1"; shift
  mkdir -p .repro_tmp
  /usr/bin/time -v deno run -A "$@" main.ts 1>.repro_tmp/out 2>.repro_tmp/time || true
  local kb mb
  kb="$(awk -F': ' '/Maximum resident set size/{print $2}' .repro_tmp/time)"
  mb=$(( kb / 1024 ))
  PEAK[$key]=$mb
  sed 's/^/  /' .repro_tmp/out
  printf 'peak RSS: %s MB\n' "$mb"
}

reset() { rm -rf "$DENO_DIR" deno.lock; printf '%s\n' "{ $1 }" > deno.json; }

hr "deno version"
deno --version

hr "npm packument sizes for drizzle-orm"
printf 'full packument (application/json):                 %s bytes\n' \
  "$(curl -s -H 'Accept: application/json' https://registry.npmjs.org/drizzle-orm | wc -c)"
printf 'abbreviated packument (vnd.npm.install-v1+json):   %s bytes\n' \
  "$(curl -s -H 'Accept: application/vnd.npm.install-v1+json' https://registry.npmjs.org/drizzle-orm | wc -c)"

hr "CASE 1  ISSUE: minimumDependencyAge in deno.json"
reset "\"minimumDependencyAge\": \"P14D\", $IMP"
deno install >/dev/null
reg_size
measure issue

hr "CASE 2  BASELINE: no setting"
reset "$IMP"
deno install >/dev/null
reg_size
measure baseline

hr "CASE 3  WORKAROUND: age check at install, purge metadata, run without it"
reset "$IMP"
echo "-- deno install --minimum-dependency-age=P14D"
deno install --minimum-dependency-age=P14D >/dev/null
reg_size
echo "-- deno run BEFORE purge (cache still holds the full packument):"
measure wa_before
echo "-- purge cached registry metadata (keep package tarballs and deno.lock):"
rm -f "$DENO_DIR"/npm/registry.npmjs.org/*/registry.json
reg_size
echo "-- deno run AFTER purge:"
measure wa_after
reg_size

hr "SUMMARY (peak RSS)"
printf '%-42s %s MB\n' "CASE 1 issue (minimumDependencyAge on)" "${PEAK[issue]}"
printf '%-42s %s MB\n' "CASE 2 baseline (off)"                  "${PEAK[baseline]}"
printf '%-42s %s MB\n' "CASE 3 workaround, before purge"        "${PEAK[wa_before]}"
printf '%-42s %s MB\n' "CASE 3 workaround, after purge"         "${PEAK[wa_after]}"
