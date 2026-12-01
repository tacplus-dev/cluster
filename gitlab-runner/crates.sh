# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# Every runner's pre_build_script (render.sh puts it into each runner's [[runners]], its comments and blank lines
# left out, @CRATES_CACHE@ the pin's crates_cache): the job's crates through tacplus-dev/cloud's crates.io proxy
# (cloud#136), never through the Cloud NAT (#83). Cargo reads [source] from a config file only, not from the
# environment, so the job gets one: CARGO_HOME's config.toml (HOME's .cargo without one), or, when that is not
# writable, the .cargo/config.toml of CI_BUILDS_DIR, above the project's checkout. A job never fails for the proxy: it
# probes the proxy's config.json first (10 s: a cold start takes a few), and only a registry's answer writes the
# replacement; anything else writes none, says so in one line, and the job fetches from crates.io. The block is
# between its two marker lines, removed first, so a CARGO_HOME a cache restored never keeps it with the proxy down;
# a config that replaces crates-io itself is left as it is. POSIX sh (the job image's shell), in a subshell that
# never fails the job (set -e is off under ||).
(
  registry='@CRATES_CACHE@'
  url=${registry#sparse+}
  begin='# tacplus-crates: the crates.io proxy (tacplus-dev/cluster#83), written by the runner'
  end='# tacplus-crates end'
  dir=${CARGO_HOME:-${HOME:-/tmp}/.cargo}
  if ! { mkdir -p "$dir" && touch "$dir/config.toml"; } 2>/dev/null; then
    dir=${CI_BUILDS_DIR:-/builds}/.cargo
    { mkdir -p "$dir" && touch "$dir/config.toml"; } 2>/dev/null ||
      { echo "crates.io proxy $url: no writable Cargo config: crates from crates.io"; exit 0; }
  fi
  config=$dir/config.toml
  if grep -qxF "$begin" "$config"; then
    awk -v b="$begin" -v e="$end" '$0 == b { s = 1 } !s { print } $0 == e { s = 0 }' "$config" > "$config.tacplus" &&
      cat "$config.tacplus" > "$config"
    rm -f "$config.tacplus"
  fi
  answer=
  if command -v curl >/dev/null 2>&1; then
    answer=$(curl -fsS --max-time 10 "${url}config.json" 2>/dev/null)
  elif command -v wget >/dev/null 2>&1; then
    answer=$(wget -q -T 10 -O - "${url}config.json" 2>/dev/null)
  fi
  case $answer in
    *'"dl"'*) ;;
    *) echo "crates.io proxy $url unreachable: crates from crates.io"; exit 0 ;;
  esac
  if grep -qE '^[[:space:]]*(\[source\.("?)crates-io("?)\]|source\.("?)crates-io)' "$config"; then
    echo "crates.io proxy $url: $config replaces crates-io itself: left as it is"
    exit 0
  fi
  [ -z "$(tail -c 1 "$config")" ] || echo >> "$config"
  printf '%s\n[source.crates-io]\nreplace-with = "tacplus-crates"\n[source.tacplus-crates]\nregistry = "%s"\n%s\n' \
    "$begin" "$registry" "$end" >> "$config"
  echo "crates.io proxy $url: crates from tacplus-crates ($config)"
) || :
