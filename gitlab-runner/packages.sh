# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# Every runner's pre_build_script after crates.sh (render.sh puts it into each runner's [[runners]], its comments and
# blank lines left out, @GO_CACHE@ and @MAVEN_CACHE@ the pin's package_caches, either empty for none): the job's Go
# modules and Maven artifacts through tacplus-dev/cloud's Artifact Registry remote repositories of proxy.golang.org
# and Maven Central (cloud#134), over Private Google Access, never through the Cloud NAT (#87). Their readers are the
# pods of the namespace ci by Workload Identity, so the job authenticates as its pod: the token of its service
# account from the metadata server (GKE_METADATA), as the user oauth2accesstoken. A job never fails for a cache: each
# is probed first with that token (10 s), on a module and a plugin every build fetches, and only an answer writes it
# in; anything else writes none, says so in one line, and the job fetches from proxy.golang.org or Maven Central.
#   Go: GOPROXY=<go>|https://proxy.golang.org,direct, '|' so that any error of the cache (a token that expired in a
#   long job, say) falls back as well as a 404, and NETRC a new file (mode 600) with the cache's host first, then the
#   job's own netrc. A job that sets its own GOPROXY (other than proxy.golang.org's default) keeps it.
#   Maven: HOME's .m2/settings.xml, a mirror of central to <maven> with the token, written only where the job has
#   none of its own; one this script wrote (its marker line) is replaced, or removed when the cache does not answer.
# POSIX sh (the job image's shell): the work in a subshell that never fails the job (set -e is off under ||), which
# prints the netrc's path when the Go cache answers; the exports are the job shell's own, for its script.
tacplus_netrc=$(
  go='@GO_CACHE@'
  maven='@MAVEN_CACHE@'
  mark='<!-- tacplus-packages: the Maven Central cache (tacplus-dev/cluster#87), written by the runner -->'
  settings=${HOME:-/tmp}/.m2/settings.xml
  get() {
    if command -v curl >/dev/null 2>&1; then
      curl -fsS --max-time 10 -H "$1" "$2" 2>/dev/null
    elif command -v wget >/dev/null 2>&1; then
      wget -q -T 10 --header "$1" -O - "$2" 2>/dev/null
    else
      return 1
    fi
  }
  [ -z "$maven" ] || [ ! -f "$settings" ] || ! grep -qxF "$mark" "$settings" || rm -f "$settings"
  token=$(get 'Metadata-Flavor: Google' \
      http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token |
    sed -n 's/.*"access_token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
  case $token in
    '' | *[!A-Za-z0-9._~+/=-]*) token= ;;
  esac
  if [ -n "$go" ]; then
    if [ -n "${GOPROXY:-}" ] && [ "$GOPROXY" != https://proxy.golang.org,direct ]; then
      echo "Go cache $go: the job's GOPROXY $GOPROXY left as it is" >&2
    elif [ -z "$token" ]; then
      echo "Go cache $go: no token from the metadata server: modules from proxy.golang.org" >&2
    else
      case $(get "Authorization: Bearer $token" "$go/golang.org/x/mod/@v/v0.20.0.mod") in
        'module golang.org/x/mod'*)
          host=${go#https://}
          host=${host%%/*}
          if netrc=$(umask 077 && mktemp "${TMPDIR:-/tmp}/tacplus-netrc.XXXXXX" 2>/dev/null) &&
            {
              echo "machine $host login oauth2accesstoken password $token"
              own=${NETRC:-${HOME:-/tmp}/.netrc}
              [ ! -r "$own" ] || cat "$own"
            } > "$netrc"; then
            echo "Go cache $go: modules from it, then proxy.golang.org" >&2
            echo "$netrc"
          else
            echo "Go cache $go: no netrc written: modules from proxy.golang.org" >&2
          fi ;;
        *) echo "Go cache $go unreachable: modules from proxy.golang.org" >&2 ;;
      esac
    fi
  fi
  if [ -n "$maven" ]; then
    pom=org/apache/maven/plugins/maven-clean-plugin/3.2.0/maven-clean-plugin-3.2.0.pom
    if [ -f "$settings" ]; then
      echo "Maven cache $maven: the job's $settings left as it is" >&2
    elif [ -z "$token" ]; then
      echo "Maven cache $maven: no token from the metadata server: artifacts from Maven Central" >&2
    else
      case $(get "Authorization: Bearer $token" "$maven/$pom") in
        *'<artifactId>maven-clean-plugin</artifactId>'*)
          if (umask 077 && mkdir -p "${settings%/*}" && printf '%s\n' \
              '<?xml version="1.0" encoding="UTF-8"?>' "$mark" \
              '<settings xmlns="http://maven.apache.org/SETTINGS/1.2.0">' \
              '  <servers>' \
              '    <server>' \
              '      <id>tacplus-maven</id>' \
              '      <username>oauth2accesstoken</username>' \
              "      <password>$token</password>" \
              '    </server>' \
              '  </servers>' \
              '  <mirrors>' \
              '    <mirror>' \
              '      <id>tacplus-maven</id>' \
              "      <url>$maven</url>" \
              '      <mirrorOf>central</mirrorOf>' \
              '    </mirror>' \
              '  </mirrors>' \
              '</settings>' > "$settings") 2>/dev/null; then
            echo "Maven cache $maven: artifacts from it ($settings)" >&2
          else
            rm -f "$settings"
            echo "Maven cache $maven: no writable $settings: artifacts from Maven Central" >&2
          fi ;;
        *) echo "Maven cache $maven unreachable: artifacts from Maven Central" >&2 ;;
      esac
    fi
  fi
) || tacplus_netrc=
if [ -n "$tacplus_netrc" ]; then
  export GOPROXY='@GO_CACHE@|https://proxy.golang.org,direct' NETRC="$tacplus_netrc"
fi
unset tacplus_netrc
