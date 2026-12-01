#!/usr/bin/env bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# Tests the Go and Maven caches' half here (#87; tacplus-dev/cloud#134): with gitlab-runner/pin.yaml's package_caches
# set, render.sh puts gitlab-runner/packages.sh, the pinned URLs in it, into every runner's config.toml as its
# pre_build_script, after crates.sh when crates_cache is set too, and with both empty puts none; a URL that is not an
# Artifact Registry repository of its format is refused. Then the rendered script itself, sourced by sh as the job's
# shell does, against a stub curl (and a stub wget) answering for the metadata server and the caches: both caches
# answering the pod's token export GOPROXY=<go>|https://proxy.golang.org,direct and NETRC (mode 600, the cache's host
# first, the job's own netrc after) and write HOME's .m2/settings.xml (a valid mirror of central with the token); a
# cache that does not answer, no token, a token that is not one, or no curl nor wget writes none of it and says so in
# one line; a GOPROXY or a settings.xml of the job's own is left as it is, one this script wrote is removed with the
# cache down; and under bash -e the job goes on whatever happens. Needs bash, yq and helm.
#
#   tests/packages_test.sh
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0
fail() { echo "FAIL $*"; failed=1; }
ok() { echo "ok   $*"; }

go=https://us-central1-go.pkg.dev/tacplus-dev/go
maven=https://us-central1-maven.pkg.dev/tacplus-dev/maven
crates='sparse+https://crates-123456789012.us-central1.run.app/index/'
token=ya29.c.b0AXv0zT-token_1
fixture=$here/tests/fixtures/render/deployments.yaml

# pin GO MAVEN [CRATES]: the pin with these caches.
pin() {
  G=$1 M=$2 C=${3:-} yq '.package_caches.go = strenv(G) | .package_caches.maven = strenv(M) | .crates_cache = strenv(C)' \
    "$here/gitlab-runner/pin.yaml" > "$work/pin.yaml"
}
# script CI I: the pre_build_script of the Ith runner's config.toml in CI's render.
script() { yq ea "[select(.kind == \"ConfigMap\")] | .[$2].data.\"config.template.toml\"" "$1" | yq -p toml '.runners[0].pre_build_script // ""'; }
strip() { grep -vE '^[[:space:]]*(#|$)' "$here/gitlab-runner/$1"; }
runners=$(ls "$here/gitlab-runner/runners" | wc -l)
# render NAME EXPECTED: every runner's pre_build_script is EXPECTED.
render() {
  if RUNNER_PIN=$work/pin.yaml "$here/render.sh" "$fixture" "$work/out" > "$work/log" 2>&1; then
    local ci=$work/out/20-ci.yaml n=0 i
    for ((i = 0; i < $(yq ea '[select(.kind == "ConfigMap")] | length' "$ci"); i++)); do
      [ "$(script "$ci" "$i")" = "$2" ] && n=$((n + 1))
    done
    [ "$n" = "$runners" ] && ok "$1: each of the $runners runners' pre_build_script" || fail "$1: $n of $runners runners"
  else
    fail "$1: render.sh failed: $(cat "$work/log")"
  fi
}
packages=$(strip packages.sh | sed -e "s|@GO_CACHE@|$go|g" -e "s|@MAVEN_CACHE@|$maven|g")
pin "$go" "$maven"
render "both caches pinned: packages.sh with both URLs" "$packages"
yq 'select(.kind == "ConfigMap") | .data."config.template.toml"' "$work/out/20-ci.yaml" | grep -qE '@(GO|MAVEN)_CACHE@' &&
  fail "a placeholder is left in the render" || ok "no placeholder is left in the render"
grep -q "the package caches $go $maven" "$work/log" && ok "the render says the caches it pins" || fail "the render's log: $(cat "$work/log")"
cp "$work/out/20-ci.yaml" "$work/with.yaml"
pin "$go" "$maven" "$crates"
render "with crates_cache: crates.sh, then packages.sh" "$(strip crates.sh | sed "s|@CRATES_CACHE@|$crates|")
$packages"
pin "$go" ""
render "Go only: packages.sh, its Maven URL empty" "$(strip packages.sh | sed -e "s|@GO_CACHE@|$go|g" -e "s|@MAVEN_CACHE@||g")"
cp "$work/out/20-ci.yaml" "$work/go-only.yaml"
pin "" ""
if RUNNER_PIN=$work/pin.yaml "$here/render.sh" "$fixture" "$work/out" > "$work/log" 2>&1; then
  ! grep -q 'pre_build_script' "$work/out/20-ci.yaml" && grep -q 'no package caches' "$work/log" &&
    ok "both empty (and no crates_cache): no pre_build_script in any runner" || fail "both empty renders a pre_build_script"
else
  fail "render.sh failed with package_caches empty: $(cat "$work/log")"
fi
for bad in "go http://us-central1-go.pkg.dev/tacplus-dev/go" "go https://us-central1-docker.pkg.dev/tacplus-dev/go" \
    "go $go/" "go https://proxy.golang.org" "go $go|x" "maven $go" "maven https://repo1.maven.org/maven2" \
    "maven $maven'''" "maven https://us-central1-maven.pkg.dev/tacplus-dev"; do
  set -- $bad
  [ "$1" = go ] && pin "$2" "" || pin "" "$2"
  if RUNNER_PIN=$work/pin.yaml "$here/render.sh" "$fixture" "$work/out" > "$work/log" 2>&1; then
    fail "package_caches.$1 [$2] is rendered"
  elif grep -q "package_caches.$1" "$work/log"; then ok "package_caches.$1 [$2] is refused"
  else fail "package_caches.$1 [$2]: $(cat "$work/log")"; fi
done

# The script, as rendered, against the stubs.
[ -f "$work/with.yaml" ] && script "$work/with.yaml" 0 > "$work/script.sh" 2>/dev/null && [ -s "$work/script.sh" ] &&
  script "$work/go-only.yaml" 0 > "$work/go-only.sh" 2>/dev/null || { fail "no rendered script to run"; echo "packages tests failed"; exit 1; }
stubs=$work/stubs bare=$work/bare
mkdir -p "$stubs" "$bare"
# curl and wget: the metadata server answers STUB_TOKEN's token (none: a 404; bad: one with a quote and a space) to
# Metadata-Flavor: Google only; each cache answers its probe to that token only when STUB_GO or STUB_MAVEN is up,
# times out when timeout, a 403 otherwise; each call's arguments into STUB_LOG.
cat > "$stubs/curl" <<'EOF'
#!/bin/sh
echo "curl $*" >> "$STUB_LOG"
case "$*" in "-fsS --max-time 10 -H "*) ;; *) echo "curl: not -fsS --max-time 10 -H" >&2; exit 2 ;; esac
. "$STUB_ANSWER"
EOF
cat > "$stubs/wget" <<'EOF'
#!/bin/sh
echo "wget $*" >> "$STUB_LOG"
case "$*" in "-q -T 10 --header "*" -O - "*) ;; *) exit 2 ;; esac
. "$STUB_ANSWER"
EOF
cat > "$stubs/answer" <<'EOF'
for a; do url=$a; done
header=$5
case $url in
  http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token)
    [ "$header" = 'Metadata-Flavor: Google' ] || exit 22
    case $STUB_TOKEN in
      ok) printf '{"access_token":"%s","expires_in":3599,"token_type":"Bearer"}' "$STUB_TOKEN_VALUE" ;;
      bad) printf '{"access_token":"ya29.a\\" b<x>","expires_in":3599,"token_type":"Bearer"}' ;;
      *) exit 22 ;;
    esac ;;
  "$STUB_GO_URL"/golang.org/x/mod/@v/v0.20.0.mod)
    case $STUB_GO in timeout) exit 28 ;; up) ;; *) exit 22 ;; esac
    [ "$header" = "Authorization: Bearer $STUB_TOKEN_VALUE" ] || exit 22
    printf 'module golang.org/x/mod\n\ngo 1.22\n' ;;
  "$STUB_MAVEN_URL"/org/apache/maven/plugins/maven-clean-plugin/3.2.0/maven-clean-plugin-3.2.0.pom)
    case $STUB_MAVEN in timeout) exit 28 ;; up) ;; *) exit 22 ;; esac
    [ "$header" = "Authorization: Bearer $STUB_TOKEN_VALUE" ] || exit 22
    printf '<project>\n  <artifactId>maven-clean-plugin</artifactId>\n</project>\n' ;;
  *) exit 22 ;;
esac
EOF
chmod +x "$stubs/curl" "$stubs/wget"
mv "$stubs/answer" "$work/answer"
for t in sh grep sed rm cat mkdir mktemp stat; do ln -s "$(command -v "$t")" "$bare/$t"; done
# run CASE PATH [VAR=VALUE...]: the script sourced by sh in a fresh HOME (STUB_* up and a token unless given), then
# the job's GOPROXY and NETRC; its output in $work/CASE.out.
run() {
  local c=$1 path=$2; shift 2
  rm -rf "$work/$c" && mkdir -p "$work/$c/home" "$work/$c/tmp"
  env -i PATH="$path" HOME="$work/$c/home" TMPDIR="$work/$c/tmp" STUB_ANSWER="$work/answer" STUB_LOG="$work/$c/stub.log" \
    STUB_TOKEN=ok STUB_TOKEN_VALUE="$token" STUB_GO=up STUB_MAVEN=up STUB_GO_URL="$go" STUB_MAVEN_URL="$maven" \
    "$@" sh -c '. "$0"; echo "GOPROXY=${GOPROXY-unset}"; echo "NETRC=${NETRC-unset}"' "${SCRIPT:-$work/script.sh}" \
    > "$work/$c.out" 2>&1
}
says() { grep -qxF "$2" "$work/$1.out"; }
exported() { says "$1" "GOPROXY=$2" && says "$1" "NETRC=$3"; }
netrc() { sed -n 's/^NETRC=//p' "$work/$1.out"; }
settings() { echo "$work/$1/home/.m2/settings.xml"; }
golog="Go cache $go: modules from it, then proxy.golang.org"
gooff="Go cache $go unreachable: modules from proxy.golang.org"
mvnoff="Maven cache $maven unreachable: artifacts from Maven Central"

# Both caches answering: the exports, the netrc, the settings, a line each.
mkdir -p "$work/up/home" && printf 'machine example.com login me password own\n' > "$work/up.netrc"
run up "$stubs:$bare" NETRC="$work/up.netrc"
n=$(netrc up)
exported up "$go|https://proxy.golang.org,direct" "$n" && [ "$n" != unset ] && says up "$golog" &&
  ok "the Go cache answering: GOPROXY=$go|https://proxy.golang.org,direct and NETRC exported, said" ||
  fail "the Go cache answering: $(cat "$work/up.out")"
[ "$(cat "$n" 2>/dev/null)" = "machine us-central1-go.pkg.dev login oauth2accesstoken password $token
machine example.com login me password own" ] && [ "$(stat -c %a "$n")" = 600 ] &&
  ok "the netrc: the cache's host first with the pod's token, then the job's own NETRC, mode 600" ||
  fail "the netrc $n: $(cat "$n" 2>&1)"
s=$(settings up)
[ "$(yq -p xml -o json -I0 '.settings | del(."+@xmlns")' "$s" 2>&1)" = "{\"servers\":{\"server\":{\"id\":\"tacplus-maven\",\"username\":\"oauth2accesstoken\",\"password\":\"$token\"}},\"mirrors\":{\"mirror\":{\"id\":\"tacplus-maven\",\"url\":\"$maven\",\"mirrorOf\":\"central\"}}}" ] &&
  [ "$(stat -c %a "$s")" = 600 ] && says up "Maven cache $maven: artifacts from it ($s)" &&
  ok "the Maven cache answering: HOME's .m2/settings.xml, a valid mirror of central with the token, mode 600, said" ||
  fail "the Maven cache answering: $(cat "$work/up.out"), settings [$(cat "$s" 2>&1)]"
grep -qxF "curl -fsS --max-time 10 -H Metadata-Flavor: Google http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token" "$work/up/stub.log" &&
  grep -qxF "curl -fsS --max-time 10 -H Authorization: Bearer $token $go/golang.org/x/mod/@v/v0.20.0.mod" "$work/up/stub.log" &&
  grep -qxF "curl -fsS --max-time 10 -H Authorization: Bearer $token $maven/org/apache/maven/plugins/maven-clean-plugin/3.2.0/maven-clean-plugin-3.2.0.pom" "$work/up/stub.log" &&
  ok "the token from the metadata server, each cache probed with it, 10 s at most" || fail "the calls: $(cat "$work/up/stub.log")"
! grep -qF "$token" "$work/up.out" && ok "the token is never in the job's log" || fail "the token is in the log: $(cat "$work/up.out")"
# HOME's .netrc, without NETRC; run twice, the settings it wrote replaced, not left as the job's.
mkdir -p "$work/again/home" && c=$work/again && printf 'machine a login b password c\n' > "$c/home/.netrc" && mkdir -p "$c/tmp"
for _ in 1 2; do
  env -i PATH="$stubs:$bare" HOME="$c/home" TMPDIR="$c/tmp" STUB_ANSWER="$work/answer" STUB_LOG=/dev/null STUB_TOKEN=ok \
    STUB_TOKEN_VALUE="$token" STUB_GO=up STUB_MAVEN=up STUB_GO_URL="$go" STUB_MAVEN_URL="$maven" \
    sh -c '. "$0"; echo "NETRC=$NETRC"' "$work/script.sh" > "$c.out" 2>&1
done
[ "$(sed -n 2p "$(sed -n 's/^NETRC=//p' "$c.out")")" = "machine a login b password c" ] &&
  grep -qxF "Maven cache $maven: artifacts from it ($c/home/.m2/settings.xml)" "$c.out" &&
  ok "HOME's .netrc after the cache's; run twice, its own settings.xml written again" || fail "run twice: $(cat "$c.out")"
# wget, when there is no curl.
ln -s "$stubs/wget" "$bare/wget"
run wget "$bare"
exported wget "$go|https://proxy.golang.org,direct" "$(netrc wget)" && [ -s "$(settings wget)" ] &&
  grep -qxF "wget -q -T 10 --header Authorization: Bearer $token -O - $go/golang.org/x/mod/@v/v0.20.0.mod" "$work/wget/stub.log" &&
  ok "no curl: wget, 10 s at most" || fail "wget: $(cat "$work/wget.out") $(cat "$work/wget/stub.log")"
rm "$bare/wget"
# The caches down, however, or no token: nothing exported nor written, a line each.
for stub in down timeout; do
  run "$stub" "$stubs:$bare" STUB_GO=$stub STUB_MAVEN=$stub
  exported "$stub" unset unset && [ ! -e "$(settings "$stub")" ] && says "$stub" "$gooff" && says "$stub" "$mvnoff" &&
    [ -z "$(ls "$work/$stub/tmp")" ] && ok "the caches $stub: nothing exported nor written, a line each" ||
    fail "the caches $stub: $(cat "$work/$stub.out")"
done
run go-down "$stubs:$bare" STUB_GO=down
exported go-down unset unset && [ -s "$(settings go-down)" ] && ok "the Go cache down, Maven's up: Maven's settings only" ||
  fail "the Go cache down: $(cat "$work/go-down.out")"
run maven-down "$stubs:$bare" STUB_MAVEN=down
exported maven-down "$go|https://proxy.golang.org,direct" "$(netrc maven-down)" && [ ! -e "$(settings maven-down)" ] &&
  ok "the Maven cache down, Go's up: Go's exports only" || fail "the Maven cache down: $(cat "$work/maven-down.out")"
for t in none bad; do
  run "token-$t" "$stubs:$bare" STUB_TOKEN=$t
  exported "token-$t" unset unset && [ ! -e "$(settings "token-$t")" ] &&
    says "token-$t" "Go cache $go: no token from the metadata server: modules from proxy.golang.org" &&
    says "token-$t" "Maven cache $maven: no token from the metadata server: artifacts from Maven Central" &&
    ! grep -q 'Bearer' "$work/token-$t/stub.log" && ok "the token $t: no cache probed, nothing written, a line each" ||
    fail "the token $t: $(cat "$work/token-$t.out")"
done
run no-tool "$bare"
exported no-tool unset unset && [ ! -e "$(settings no-tool)" ] && ok "no curl nor wget: nothing exported nor written" ||
  fail "no curl nor wget: $(cat "$work/no-tool.out")"
# The job's own: a GOPROXY of its own is kept (proxy.golang.org's default is not one), a settings.xml of its own too.
run own-goproxy "$stubs:$bare" GOPROXY=off
exported own-goproxy off unset && says own-goproxy "Go cache $go: the job's GOPROXY off left as it is" &&
  ok "the job's GOPROXY=off left as it is, said" || fail "the job's GOPROXY: $(cat "$work/own-goproxy.out")"
run default-goproxy "$stubs:$bare" GOPROXY=https://proxy.golang.org,direct
exported default-goproxy "$go|https://proxy.golang.org,direct" "$(netrc default-goproxy)" &&
  ok "GOPROXY at proxy.golang.org's default: the cache before it" || fail "the default GOPROXY: $(cat "$work/default-goproxy.out")"
c=$work/own-settings
mkdir -p "$c/home/.m2" "$c/tmp" && printf '<settings/>\n' > "$c/home/.m2/settings.xml"
env -i PATH="$stubs:$bare" HOME="$c/home" TMPDIR="$c/tmp" STUB_ANSWER="$work/answer" STUB_LOG=/dev/null STUB_TOKEN=ok \
  STUB_TOKEN_VALUE="$token" STUB_GO=up STUB_MAVEN=up STUB_GO_URL="$go" STUB_MAVEN_URL="$maven" sh "$work/script.sh" > "$c.out" 2>&1
[ "$(cat "$c/home/.m2/settings.xml")" = '<settings/>' ] && grep -qxF "Maven cache $maven: the job's $c/home/.m2/settings.xml left as it is" "$c.out" &&
  ok "a settings.xml of the job's own left as it is, said" || fail "its own settings: $(cat "$c.out")"
# One this script wrote, with the cache down: removed.
c=$work/stale
mkdir -p "$c/home/.m2" "$c/tmp" && cp "$(settings up)" "$c/home/.m2/settings.xml"
env -i PATH="$stubs:$bare" HOME="$c/home" TMPDIR="$c/tmp" STUB_ANSWER="$work/answer" STUB_LOG=/dev/null STUB_TOKEN=ok \
  STUB_TOKEN_VALUE="$token" STUB_GO=up STUB_MAVEN=down STUB_GO_URL="$go" STUB_MAVEN_URL="$maven" sh "$work/script.sh" > "$c.out" 2>&1
[ ! -e "$c/home/.m2/settings.xml" ] && grep -qxF "$mvnoff" "$c.out" && ok "the Maven cache down: the settings it wrote before removed" ||
  fail "a stale settings.xml: $(cat "$c.out")"
# HOME not writable: no settings, said; the Go half goes on.
: > "$work/file"
run read-only "$stubs:$bare" HOME="$work/file"
exported read-only "$go|https://proxy.golang.org,direct" "$(netrc read-only)" &&
  says read-only "Maven cache $maven: no writable $work/file/.m2/settings.xml: artifacts from Maven Central" &&
  ok "HOME not writable: no settings, said; Go's exports" || fail "HOME not writable: $(cat "$work/read-only.out")"
# Go only pinned: no Maven probe, nothing for Maven.
SCRIPT=$work/go-only.sh run go-only "$stubs:$bare"
exported go-only "$go|https://proxy.golang.org,direct" "$(netrc go-only)" && [ ! -e "$(settings go-only)" ] &&
  ! grep -q 'maven' "$work/go-only/stub.log" && ! grep -q Maven "$work/go-only.out" &&
  ok "Go only pinned: Go's exports, no Maven probe nor line" || fail "Go only: $(cat "$work/go-only.out")"
# Under bash -e (GitLab Runner's bash), nothing it meets stops the job; and its exports are the job's.
for stub in down up; do
  if env -i PATH="$stubs:$bare:$(dirname "$(command -v bash)")" HOME="$work/file" TMPDIR="$work/file" STUB_ANSWER="$work/answer" \
      STUB_LOG=/dev/null STUB_TOKEN=ok STUB_TOKEN_VALUE="$token" STUB_GO=$stub STUB_MAVEN=$stub STUB_GO_URL="$go" \
      STUB_MAVEN_URL="$maven" bash -eo pipefail -c "$(cat "$work/script.sh"); echo the job goes on" > "$work/bash.out" 2>&1 &&
      [ "$(tail -n 1 "$work/bash.out")" = "the job goes on" ]; then
    ok "under bash -e, the caches $stub and nowhere to write, the job goes on"
  else
    fail "under bash -e, the caches $stub: $(cat "$work/bash.out")"
  fi
done
if env -i PATH="$stubs:$bare:$(dirname "$(command -v bash)")" HOME="$work/bash-up" TMPDIR="$work" STUB_ANSWER="$work/answer" \
    STUB_LOG=/dev/null STUB_TOKEN=ok STUB_TOKEN_VALUE="$token" STUB_GO=up STUB_MAVEN=up STUB_GO_URL="$go" \
    STUB_MAVEN_URL="$maven" bash -eo pipefail -c "$(cat "$work/script.sh"); sh -c 'echo \$GOPROXY'" > "$work/bash.out" 2>&1 &&
    [ "$(tail -n 1 "$work/bash.out")" = "$go|https://proxy.golang.org,direct" ]; then
  ok "under bash -e, the caches up: the job's commands see GOPROXY"
else
  fail "under bash -e, the caches up: $(cat "$work/bash.out")"
fi

[ "$failed" = 0 ] && echo "all packages tests passed" || { echo "packages tests failed"; exit 1; }
