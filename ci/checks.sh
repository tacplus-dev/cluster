#!/usr/bin/env bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# The repository's tests, every tests/*_test.sh: the validate job's tests and the local gate. Need bash, git, jq,
# yq, kubectl, kube-apiserver and etcd (ci/tools.sh puts them into bin/), openssl, sha256sum, tar, and curl with raw.githubusercontent.com
# (tests/spot_pool_test.sh reads tacplus-dev/cloud's stacks/dev on its main, #41).
#
#   ci/checks.sh
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
export PATH=$here/bin:$PATH
failed=0
for t in "$here"/tests/*_test.sh; do
  echo "== ${t#"$here"/}"
  "$t" || failed=1
done
[ "$failed" = 0 ] && echo "all checks passed" || { echo "checks failed"; exit 1; }
