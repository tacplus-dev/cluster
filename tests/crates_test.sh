#!/usr/bin/env bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# Tests the crates.io proxy's half here (#83; tacplus-dev/cloud#136): with gitlab-runner/pin.yaml's crates_cache set,
# render.sh puts gitlab-runner/crates.sh, the pinned URL in it, into every runner's config.toml as its
# pre_build_script, and with it empty puts none; a crates_cache that is not a sparse registry on run.app is refused.
# Then the rendered script itself, run by sh against a stub curl (and a stub wget): the proxy answering writes the
# replacement into CARGO_HOME's config.toml (HOME's .cargo without one) once, the config's own lines kept, a valid
# TOML; CI_BUILDS_DIR's .cargo when CARGO_HOME is not writable; the proxy refusing, timing out (curl's 10 s) or
# answering an error, or no curl nor wget, writes none and prints the one line, and a block a cache kept is removed;
# a config that replaces crates-io itself is left alone; and under bash -e the job goes on whatever happens. Needs
# bash, yq and helm.
#
#   tests/crates_test.sh
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0
fail() { echo "FAIL $*"; failed=1; }
ok() { echo "ok   $*"; }

registry='sparse+https://crates-123456789012.us-central1.run.app/index/'
url=${registry#sparse+}
line="crates.io proxy $url unreachable: crates from crates.io"
fixture=$here/tests/fixtures/render/deployments.yaml

# The render: every runner's pre_build_script is crates.sh with the pinned URL, its comments and blank lines out.
pin() { yq ".crates_cache = \"$1\" | .package_caches = {\"go\": \"\", \"maven\": \"\"}" "$here/gitlab-runner/pin.yaml" > "$work/pin.yaml"; }
# script CI I: the pre_build_script of the Ith runner's config.toml in CI's render.
script() { yq ea "[select(.kind == \"ConfigMap\")] | .[$2].data.\"config.template.toml\"" "$1" | yq -p toml '.runners[0].pre_build_script // ""'; }
pin "$registry"
if RUNNER_PIN=$work/pin.yaml "$here/render.sh" "$fixture" "$work/out" > "$work/log" 2>&1; then
  ci=$work/out/20-ci.yaml
  runners=$(ls "$here/gitlab-runner/runners" | wc -l)
  expected=$(grep -vE '^[[:space:]]*(#|$)' "$here/gitlab-runner/crates.sh" | sed "s|@CRATES_CACHE@|$registry|")
  n=0
  for ((i = 0; i < $(yq ea '[select(.kind == "ConfigMap")] | length' "$ci"); i++)); do
    [ "$(script "$ci" "$i")" = "$expected" ] && n=$((n + 1))
  done
  [ "$n" = "$runners" ] && ok "each of the $runners runners runs crates.sh, the pinned URL in it, as its pre_build_script" ||
    fail "$n of $runners runners run crates.sh with the pinned URL"
  yq 'select(.kind == "ConfigMap") | .data."config.template.toml"' "$ci" | grep -q '@CRATES_CACHE@' &&
    fail "a placeholder is left in the render" || ok "no placeholder is left in the render"
  script "$ci" 0 | grep -q "^  registry='$registry'\$" && ok "the script names the pinned registry" || fail "the script does not name $registry"
  grep -q "crates.io proxy $url" "$work/log" && ok "the render says the proxy it pins" || fail "the render's log: $(cat "$work/log")"
  cp "$ci" "$work/with.yaml"
else
  fail "render.sh failed with crates_cache set: $(cat "$work/log")"
fi
pin ""
if RUNNER_PIN=$work/pin.yaml "$here/render.sh" "$fixture" "$work/out" > "$work/log" 2>&1; then
  ! grep -q 'pre_build_script' "$work/out/20-ci.yaml" && ok "an empty crates_cache puts no pre_build_script in any runner" ||
    fail "an empty crates_cache renders a pre_build_script"
else
  fail "render.sh failed with crates_cache empty: $(cat "$work/log")"
fi
for bad in 'https://crates-1.us-central1.run.app/index/' 'sparse+http://crates-1.us-central1.run.app/index/' \
    'sparse+https://crates.example.com/index/' 'sparse+https://crates-1.us-central1.run.app/index' \
    "sparse+https://crates-1.us-central1.run.app/index/'x" "sparse+https://a'''b.run.app/index/"; do
  pin "$bad"
  if RUNNER_PIN=$work/pin.yaml "$here/render.sh" "$fixture" "$work/out" > "$work/log" 2>&1; then
    fail "crates_cache [$bad] is rendered"
  elif grep -q "crates_cache" "$work/log"; then ok "crates_cache [$bad] is refused"
  else fail "crates_cache [$bad]: $(cat "$work/log")"; fi
done

# The script, as rendered, against the stubs.
[ -f "$work/with.yaml" ] && script "$work/with.yaml" 0 > "$work/script.sh" 2>/dev/null && [ -s "$work/script.sh" ] || { fail "no rendered script to run"; echo "crates tests failed"; exit 1; }
stubs=$work/stubs bare=$work/bare
mkdir -p "$stubs" "$bare"
# curl and wget: STUB=up answers the registry's config, refused exits 7, timeout 28 (said only with --max-time 10),
# error 22 (-f on a 503); each call's arguments into STUB_LOG.
cat > "$stubs/curl" <<'EOF'
#!/bin/sh
echo "curl $*" >> "$STUB_LOG"
case "$*" in *"--max-time 10 "*) ;; *) echo "curl: no --max-time 10" >&2; exit 2 ;; esac
case $STUB in
  up) case "$*" in *"$STUB_URL"config.json) printf '{"dl":"https://x.run.app/crates"}' ;; *) exit 22 ;; esac ;;
  refused) echo "curl: (7) Failed to connect" >&2; exit 7 ;;
  timeout) echo "curl: (28) Operation timed out after 10000 milliseconds" >&2; exit 28 ;;
  error) echo "curl: (22) The requested URL returned error: 503" >&2; exit 22 ;;
esac
EOF
cat > "$stubs/wget" <<'EOF'
#!/bin/sh
echo "wget $*" >> "$STUB_LOG"
case $STUB in
  up) case "$*" in *"-T 10 "*"$STUB_URL"config.json) printf '{"dl":"https://x.run.app/crates"}' ;; *) exit 1 ;; esac ;;
  *) exit 4 ;;
esac
EOF
chmod +x "$stubs/curl" "$stubs/wget"
for t in sh mkdir touch grep awk cat rm tail; do ln -s "$(command -v "$t")" "$bare/$t"; done
# run CASE STUB PATH [VAR=VALUE...]: the script by sh in a fresh HOME, its output in $work/CASE.out.
run() {
  local c=$1 stub=$2 path=$3; shift 3
  rm -rf "$work/$c" && mkdir -p "$work/$c/home" "$work/$c/builds"
  env -i PATH="$path" HOME="$work/$c/home" CI_BUILDS_DIR="$work/$c/builds" STUB="$stub" STUB_URL="$url" \
    STUB_LOG="$work/$c/stub.log" "$@" sh "$work/script.sh" > "$work/$c.out" 2>&1
}
block="# tacplus-crates: the crates.io proxy (tacplus-dev/cluster#83), written by the runner
[source.crates-io]
replace-with = \"tacplus-crates\"
[source.tacplus-crates]
registry = \"$registry\"
# tacplus-crates end"
# The proxy answering: the replacement in HOME's .cargo, after the config's own lines (no newline at their end), once
# however often it runs, a valid TOML that Cargo reads as crates-io replaced.
mkdir -p "$work/up/home/.cargo"
run up up "$stubs:$bare"
cfg=$work/up/home/.cargo/config.toml
[ "$(cat "$cfg")" = "$block" ] && [ "$(cat "$work/up.out")" = "crates.io proxy $url: crates from tacplus-crates ($cfg)" ] &&
  ok "the proxy answering: the replacement written into HOME's .cargo/config.toml, said" ||
  fail "the proxy answering: [$(cat "$work/up.out")], config [$(cat "$cfg" 2>/dev/null)]"
c=$work/again
mkdir -p "$c/home/.cargo" && printf '[net]\nretry = 3' > "$c/home/.cargo/config.toml"
for _ in 1 2; do
  env -i PATH="$stubs:$bare" HOME="$c/home" CI_BUILDS_DIR="$c/builds" STUB=up STUB_URL="$url" STUB_LOG="$c/stub.log" \
    sh "$work/script.sh" > "$c.out" 2>&1
done
[ "$(cat "$c/home/.cargo/config.toml")" = "[net]
retry = 3
$block" ] && ok "run twice on a config of its own: its lines kept, the replacement once" ||
  fail "run twice: $(cat "$c/home/.cargo/config.toml")"
[ "$(yq -p toml -o json -I0 '.' "$c/home/.cargo/config.toml")" = "{\"net\":{\"retry\":3},\"source\":{\"crates-io\":{\"replace-with\":\"tacplus-crates\"},\"tacplus-crates\":{\"registry\":\"$registry\"}}}" ] &&
  ok "the config is a valid TOML: crates-io replaced with tacplus-crates, the pinned registry" ||
  fail "the config reads as $(yq -p toml -o json -I0 '.' "$c/home/.cargo/config.toml" 2>&1)"
grep -q "curl -fsS --max-time 10 ${url}config.json" "$work/up/stub.log" && ok "the probe is a GET of ${url}config.json, 10 s at most" ||
  fail "the probe: $(cat "$work/up/stub.log")"
# CARGO_HOME, when set, is where it writes; when not writable, CI_BUILDS_DIR's .cargo, above the checkout.
run cargo-home up "$stubs:$bare" CARGO_HOME="$work/cargo-home/cargo"
[ "$(cat "$work/cargo-home/cargo/config.toml" 2>/dev/null)" = "$block" ] && [ ! -e "$work/cargo-home/home/.cargo" ] &&
  ok "CARGO_HOME set: its config.toml" || fail "CARGO_HOME set: $(cat "$work/cargo-home.out")"
# (a path under a file: not writable, even by root)
: > "$work/ro"
run read-only up "$stubs:$bare" CARGO_HOME="$work/ro/cargo"
[ "$(cat "$work/read-only/builds/.cargo/config.toml" 2>/dev/null)" = "$block" ] &&
  ok "CARGO_HOME not writable: CI_BUILDS_DIR's .cargo/config.toml" || fail "CARGO_HOME not writable: $(cat "$work/read-only.out")"
# wget, when there is no curl.
ln -s "$stubs/wget" "$bare/wget"
run wget up "$bare"
[ "$(cat "$work/wget/home/.cargo/config.toml" 2>/dev/null)" = "$block" ] && grep -q -- "-T 10 -O - ${url}config.json" "$work/wget/stub.log" &&
  ok "no curl: wget probes, 10 s at most" || fail "wget: $(cat "$work/wget.out")"
rm "$bare/wget"
# The proxy down, however: nothing written, the one line, the job's fetch from crates.io.
for stub in refused timeout error; do
  run "$stub" "$stub" "$stubs:$bare"
  [ "$(cat "$work/$stub.out")" = "$line" ] && [ ! -s "$work/$stub/home/.cargo/config.toml" ] &&
    ok "the proxy $stub: no replacement, one line" || fail "the proxy $stub: [$(cat "$work/$stub.out")]"
done
run no-tool up "$bare"
[ "$(cat "$work/no-tool.out")" = "$line" ] && [ ! -s "$work/no-tool/home/.cargo/config.toml" ] &&
  ok "no curl nor wget: no replacement, one line" || fail "no curl nor wget: [$(cat "$work/no-tool.out")]"
# A block a cache kept (the proxy up in an earlier job) is removed with the proxy down; the config's own lines stay.
c=$work/cached
mkdir -p "$c/home/.cargo" && printf '[net]\nretry = 3\n%s\n[build]\njobs = 2\n' "$block" > "$c/home/.cargo/config.toml"
env -i PATH="$stubs:$bare" HOME="$c/home" STUB=refused STUB_URL="$url" STUB_LOG="$c/stub.log" sh "$work/script.sh" > "$c.out" 2>&1
[ "$(cat "$c/home/.cargo/config.toml")" = "[net]
retry = 3
[build]
jobs = 2" ] && ok "the proxy down: a cached replacement removed, the config's own lines kept" ||
  fail "a cached replacement: $(cat "$c/home/.cargo/config.toml")"
# A config that replaces crates-io itself (vendored, say): left as it is.
c=$work/own
mkdir -p "$c/home/.cargo" && printf '[source.crates-io]\nreplace-with = "vendored"\n' > "$c/home/.cargo/config.toml"
env -i PATH="$stubs:$bare" HOME="$c/home" STUB=up STUB_URL="$url" STUB_LOG="$c/stub.log" sh "$work/script.sh" > "$c.out" 2>&1
[ "$(cat "$c/home/.cargo/config.toml")" = '[source.crates-io]
replace-with = "vendored"' ] && grep -q 'replaces crates-io itself' "$c.out" &&
  ok "a config replacing crates-io itself is left as it is, said" || fail "its own replacement: $(cat "$c/home/.cargo/config.toml")"
# Under bash -e (GitLab Runner's bash), nothing it meets stops the job: no writable config, no proxy.
: > "$work/nowhere"
if env -i PATH="$stubs:$bare:$(dirname "$(command -v bash)")" HOME="$work/nowhere" CI_BUILDS_DIR="$work/nowhere" STUB=refused \
    STUB_URL="$url" STUB_LOG=/dev/null bash -eo pipefail -c "$(cat "$work/script.sh"); echo the job goes on" > "$work/bash.out" 2>&1 &&
    [ "$(tail -n 1 "$work/bash.out")" = "the job goes on" ]; then
  ok "under bash -e, with nowhere to write it, the job goes on: $(head -n 1 "$work/bash.out")"
else
  fail "under bash -e: $(cat "$work/bash.out")"
fi

[ "$failed" = 0 ] && echo "all crates tests passed" || { echo "crates tests failed"; exit 1; }
