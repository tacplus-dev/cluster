#!/usr/bin/env bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# Tests ci's admission policies, as the fixture's render has them, on a real API server: envtest's kube-apiserver and
# etcd (ci/tools.sh, 1.36), with no node, no controller and no network beyond 127.0.0.1. The pods are created as a
# server-side dry run, so every admission policy runs and nothing is stored.
#
#   - ci-ghcr-cache (#88): a job pod's ghcr.io images in ci, its containers' (the job's image:, its services:) and its
#     init containers', by tag, by digest or both, are the same path, tag and digest under gitlab-runner/pin.yaml's
#     ghcr_cache (tacplus-dev/cloud#134's pull-through cache of ghcr.io), in their order; any other image (our helper,
#     docker.io, a host that only starts with ghcr.io) is untouched, and so is the job's CI_JOB_IMAGE; a pod with no
#     init container gains none; a pod in another namespace is untouched;
#   - ci-pods: the job pod is admitted, a privileged one still refused beside the mutation.
#
# Needs bash, yq, jq, openssl, and kube-apiserver, etcd and kubectl (ci/tools.sh puts them into bin/).
#
#   tests/admission_test.sh
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
pids=()
# Killed outright: a graceful stop of the API server takes its time, and its data is thrown away.
trap 'kill -9 "${pids[@]}" 2>/dev/null; wait 2>/dev/null; rm -rf "$work"' EXIT
failed=0
fail() { echo "FAIL $*"; failed=1; }
ok() { echo "ok   $*"; }
for b in kube-apiserver etcd kubectl; do
  command -v "$b" >/dev/null || { echo "FAIL no $b on PATH: ci/tools.sh puts it into bin/"; exit 1; }
done

"$here/render.sh" "$here/tests/fixtures/render/deployments.yaml" "$work/out" >/dev/null || { echo "FAIL render.sh"; exit 1; }
cache=$(yq -e '.ghcr_cache' "$here/gitlab-runner/pin.yaml")

# The API server, on ports of its own (other runs may share this machine), its admin a static token.
port=$((20000 + RANDOM % 20000))
openssl genrsa -out "$work/sa.key" 2048 2>/dev/null
echo "t0ken,admin,admin,system:masters" > "$work/tokens.csv"
etcd --data-dir "$work/etcd" --listen-client-urls "http://127.0.0.1:$port" \
  --advertise-client-urls "http://127.0.0.1:$port" --listen-peer-urls "http://127.0.0.1:$((port + 1))" > "$work/etcd.log" 2>&1 &
pids+=($!)
kube-apiserver --etcd-servers "http://127.0.0.1:$port" --bind-address 127.0.0.1 --secure-port $((port + 2)) \
  --cert-dir "$work/certs" --token-auth-file "$work/tokens.csv" --authorization-mode RBAC --allow-privileged \
  --service-account-issuer https://admission-test.local --service-account-key-file "$work/sa.key" \
  --service-account-signing-key-file "$work/sa.key" --service-cluster-ip-range 10.0.0.0/24 \
  --disable-admission-plugins ServiceAccount > "$work/apiserver.log" 2>&1 &
pids+=($!)
export KUBECONFIG=$work/kubeconfig
cat > "$KUBECONFIG" <<EOF
apiVersion: v1
kind: Config
clusters: [{name: test, cluster: {server: "https://127.0.0.1:$((port + 2))", insecure-skip-tls-verify: true}}]
users: [{name: admin, user: {token: t0ken}}]
contexts: [{name: test, context: {cluster: test, user: admin}}]
current-context: test
EOF
k() { kubectl "$@"; }
for _ in $(seq 60); do
  [ "$(k get --raw /readyz 2>/dev/null)" = ok ] && break
  sleep 1
done
[ "$(k get --raw /readyz 2>/dev/null)" = ok ] ||
  { echo "FAIL the API server did not start: $(tail -5 "$work/apiserver.log") $(tail -3 "$work/etcd.log")"; exit 1; }

# ci's admission policies and their bindings, as rendered.
yq 'select(.kind == "*AdmissionPolicy*")' "$work/out/20-ci.yaml" > "$work/policies.yaml"
[ "$(yq ea '[.kind] | sort | join(" ")' "$work/policies.yaml")" = \
  "MutatingAdmissionPolicy MutatingAdmissionPolicyBinding ValidatingAdmissionPolicy ValidatingAdmissionPolicyBinding" ] ||
  fail "ci's render has the admission objects [$(yq ea '[.kind] | join(" ")' "$work/policies.yaml")]"
k apply -f "$work/policies.yaml" > "$work/log" 2>&1 || { echo "FAIL the API server refused ci's policies: $(cat "$work/log")"; exit 1; }
k create namespace ci >/dev/null && k create namespace other >/dev/null

# A job pod as the Kubernetes executor makes it: the job's image, a service, the helper, the init container.
build=ghcr.io/tacplus-dev/tacplus/build:2.6@sha256:c48d0a8053f354673d6cd159a94aa5c42ff3aa09bf9fb683a733d810ae15c7b0
helper=$(yq -e '.helper' "$here/gitlab-runner/pin.yaml")
cat > "$work/pod.yaml" <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: runner-job
spec:
  initContainers:
    - name: init-permissions
      image: $helper
    - name: init-ghcr
      image: ghcr.io/tacplus-dev/looper/tools:1.2
  containers:
    - name: build
      image: $build
      env:
        - name: CI_JOB_IMAGE
          value: ghcr.io/tacplus-dev/tacplus/build:2.6
    - name: helper
      image: $helper
    - name: svc-0
      image: ghcr.io/tacplus-dev/fleet-seatrials/postgres:16
    - name: svc-1
      image: ghcr.io/tacplus-dev/tacplus/build@sha256:c48d0a8053f354673d6cd159a94aa5c42ff3aa09bf9fb683a733d810ae15c7b0
    - name: svc-2
      image: docker.io/library/alpine:3.24
    - name: svc-3
      image: ghcr.io.example.com/tacplus-dev/x:1
EOF
images() { jq -r '[(.spec.initContainers // [])[], .spec.containers[]] | map(.name + " " + .image) | .[]'; }
# A new policy is in force once the API server has compiled it: a few seconds at most.
for _ in $(seq 30); do
  k -n ci create --dry-run=server -o json -f "$work/pod.yaml" > "$work/ci.json" 2> "$work/log" &&
    [ "$(jq -r '.spec.containers[0].image' "$work/ci.json")" != "$build" ] && break
  sleep 1
done
if [ -s "$work/ci.json" ]; then
  ok "ci-pods admits a job pod"
  expected="init-permissions $helper
init-ghcr $cache/tacplus-dev/looper/tools:1.2
build $cache/${build#ghcr.io/}
helper $helper
svc-0 $cache/tacplus-dev/fleet-seatrials/postgres:16
svc-1 $cache/tacplus-dev/tacplus/build@sha256:c48d0a8053f354673d6cd159a94aa5c42ff3aa09bf9fb683a733d810ae15c7b0
svc-2 docker.io/library/alpine:3.24
svc-3 ghcr.io.example.com/tacplus-dev/x:1"
  [ "$(images < "$work/ci.json")" = "$expected" ] &&
    ok "in ci, a pod's ghcr.io images, containers' and init containers', by tag or digest, are the same under $cache; the rest untouched" ||
    fail "in ci, the pod's images are: $(diff <(echo "$expected") <(images < "$work/ci.json"))"
  [ "$(jq -r '.spec.containers[0].env[] | select(.name == "CI_JOB_IMAGE") | .value' "$work/ci.json")" = ghcr.io/tacplus-dev/tacplus/build:2.6 ] &&
    ok "the job's CI_JOB_IMAGE is untouched" || fail "CI_JOB_IMAGE is $(jq -c '.spec.containers[0].env' "$work/ci.json")"
else
  fail "the job pod in ci: $(cat "$work/log")"
fi

yq 'del(.spec.initContainers)' "$work/pod.yaml" > "$work/no-init.yaml"
k -n ci create --dry-run=server -o json -f "$work/no-init.yaml" > "$work/no-init.json" 2> "$work/log" &&
  [ "$(jq '.spec.initContainers // [] | length' "$work/no-init.json")" = 0 ] &&
  [ "$(jq -r '.spec.containers[0].image' "$work/no-init.json")" = "$cache/${build#ghcr.io/}" ] &&
  ok "a pod with no init container gains none" || fail "a pod with no init container: $(cat "$work/log") $(images < "$work/no-init.json")"

k -n other create --dry-run=server -o json -f "$work/pod.yaml" > "$work/other.json" 2> "$work/log" &&
  [ "$(images < "$work/other.json")" = "$(yq -o json "$work/pod.yaml" | images)" ] &&
  ok "outside ci, a pod's images are untouched" || fail "outside ci: $(cat "$work/log") $(images < "$work/other.json")"

yq '.spec.containers[0].securityContext.privileged = true' "$work/pod.yaml" > "$work/privileged.yaml"
! k -n ci create --dry-run=server -f "$work/privileged.yaml" > "$work/log" 2>&1 && grep -q 'no privileged container in ci' "$work/log" &&
  ok "ci-pods still refuses a privileged container" || fail "a privileged pod in ci: $(cat "$work/log")"

[ "$failed" = 0 ] && echo "admission_test: all passed" || { echo "admission_test: failed"; exit 1; }
