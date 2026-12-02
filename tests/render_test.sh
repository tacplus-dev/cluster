#!/usr/bin/env bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# Tests render.sh against fixtures: tests/fixtures/render/deployments.yaml renders to exactly
# tests/fixtures/render/out/ (one file for deploymentproxy, the storage, kernel's TokenReview ClusterRole, one per
# deployment, one for ci); kernel's ClusterRole creates tokenreviews and nothing else, and each deployment binds it
# to its own service account kernel alone, nothing naming system:auth-delegator (#67); the images are pinned by
# digest (deploymentproxy's, and the runners' and their jobs' in ci), none in ci pulled from ghcr.io, and ci's
# MutatingAdmissionPolicy ci-ghcr-cache rewriting ghcr.io to pin.yaml's ghcr_cache, bound to ci alone (#88); deploymentproxy runs as its image's user,
# named, and with a CPU limit, the rest of its Deployment the release's; ci's RBAC is in ci only; build jobs select and
# tolerate the spot pool and control and infra jobs never; each runner's jobs have HOME on an emptyDir;
# each runner has a CPU limit and a read-only root filesystem, /tmp, its home and config on emptyDirs (#37); each runner's
# pods name its token's version, a new version a new pod template, that runner's alone (#58), and no token is in it; infra's pods name its tags (cloud, cluster, deploy) and that it
# is protected refs only, and no other runner is; kick's pods name arm64, kick (#36), control's arm64, control; kick's
# jobs default to 50m and 256Mi (#39); build-light's pods name arm64, build-light, its jobs on the normal pool at 50m
# and 256Mi (#51); every runner manager runs at the PriorityClass ci-runner-manager, above its
# jobs and preempting them, and no job at any but build-report's and control's (#39); build-report's jobs are build's (the spot pool,
# its security context and ceilings) at the PriorityClass build-report, below a land's build's pods (0) and preempted by
# them, never preempting, not the cluster's default and not expendable to the autoscaler (#42), its pods naming arm64,
# build-report; the nightly's jobs (#46) are build's too, at the PriorityClass build-nightly, its pods naming arm64,
# build-nightly, and a land's build's at the PriorityClass build, each preempting the next (build above 0, build-nightly
# 0, build-report -1), never the cluster's default; control's jobs at the PriorityClass control-job, below infra's and kick's (0, none set), which preempt
# them, never preempting, not the cluster's default and not expendable (#49); control's, infra's and manager's jobs alone
# tolerate the looper pool's taint, preferring the normal pool, and wait 15 minutes for a node from 0 (#47, #68, #60);
# kick's and build-light's concurrent their own (2, 4), manager's its own (8, #60), counted before control's in the
# normal pool's room and the rest in the looper pool's, and refused beyond both, control's the rest of the normal pool's
# room and the looper pool's at its max nodes (gitlab-runner/pool.yaml), CPU or memory the bound, and runners the pool cannot hold, a second runner on its room,
# or a quantity it cannot read, are refused; build's and build-report's each the spot pool's room at its max nodes by
# their largest job, its ceilings (gitlab-runner/spot-pool.yaml, #41: one a node, 8), counted per node, the nightly's
# fixed at half of it (4, #46), and a spot pool without room for one, a fixed concurrent beyond its room, or a quantity
# it cannot read, refused;
# a deployment's own quota reaches deploymentproxy's config and the default adds nothing to the release's
# ConfigMap; each deployment with an operator has its deploy account as its tenant namespaces' reader there, and
# one without adds none (fleet-seatrials#85); deployments.yaml itself renders and passes ci/policy.sh, test-idp with its namespace and deploy Role only; a
# deployment with an operator has the operator's Role in its namespace, bound to its operator account, each grant
# within fleet-deploy, and the deploy account reads (only reads) its TenantNamespaces (#59); a
# deployment without an operator has no deploymentproxy Role and no operator binding; a removed entry renders
# nothing for it; a release
# file or chart file that does not match its checksum, every malformed entry, and a runner file that names its token
# by latest, says protected with anything but true or false, or sets what only gitlab-runner/values.yaml sets, is
# refused with a message. Needs bash, yq and helm.
#
#   tests/render_test.sh
#   UPDATE=1 tests/render_test.sh    # rewrites the expected output (review the diff)
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
fixtures=$here/tests/fixtures/render
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0
fail() { echo "FAIL $*"; failed=1; }
ok() { echo "ok   $*"; }

# The fixture renders to the expected files, byte for byte.
if "$here/render.sh" "$fixtures/deployments.yaml" "$work/out" > "$work/log" 2>&1; then
  if [ -n "${UPDATE:-}" ]; then rm -rf "$fixtures/out" && cp -R "$work/out" "$fixtures/out"; fi
  if diff -ru "$fixtures/out" "$work/out"; then ok "the fixture renders to tests/fixtures/render/out"
  else fail "the fixture's render differs from tests/fixtures/render/out (UPDATE=1 to accept)"; fi
else
  fail "render.sh failed on the fixture: $(cat "$work/log")"
fi
[ "$(ls "$work/out" 2>/dev/null | tr '\n' ' ')" = "00-deploymentproxy.yaml 05-storage.yaml 06-kernel-tokenreview.yaml 10-deployment-alpha.yaml 10-deployment-beta-2.yaml 20-ci.yaml " ] &&
  ok "one file for deploymentproxy, the storage, kernel's TokenReview right, one per deployment, one for ci" || fail "the files are: $(ls "$work/out" 2>/dev/null | tr '\n' ' ')"

dp=$work/out/00-deploymentproxy.yaml
image=$(yq 'select(.kind == "Deployment") | .spec.template.spec.containers[0].image' "$dp")
[ "$image" = "$(yq '.image' "$here/deploymentproxy/pin.yaml")" ] && [[ $image == *@sha256:* ]] &&
  ok "the image is pinned by tag and digest: $image" || fail "the image is $image"
# #31: the image's own user (distroless nonroot, 65532:65532) named in the pod, above 10000, and a CPU limit; the
# rest of the release's Deployment as it is.
run_as=$(yq 'select(.kind == "Deployment") | .spec.template.spec.securityContext | (.runAsUser | tostring) + ":" + (.runAsGroup | tostring)' "$dp")
cpu=$(yq 'select(.kind == "Deployment") | .spec.template.spec.containers[0].resources.limits.cpu' "$dp")
[ "$run_as" = 65532:65532 ] && [ "$cpu" = 500m ] &&
  ok "deploymentproxy runs as 65532:65532, its CPU limited to 500m" || fail "deploymentproxy runs as [$run_as], CPU limit [$cpu]"
diff <(yq 'select(.kind == "Deployment") | del(.spec.template.spec.securityContext.runAsUser, .spec.template.spec.securityContext.runAsGroup,
    .spec.template.spec.containers[0].resources.limits.cpu, .spec.template.spec.containers[0].image)' "$dp") \
  <(yq 'del(.spec.template.spec.containers[0].image)' "$here/deploymentproxy/release/config/manager/deployment.yaml") >/dev/null &&
  ok "the rest of deploymentproxy's Deployment is the release's" || fail "the render changed more of the release's Deployment"
quota=$(yq 'select(.kind == "ConfigMap") | .data."config.yaml" | from_yaml | .quota.deployments | to_json(0)' "$dp")
[ "$quota" = '{"beta-2":{"pods":"20","requests.cpu":"2"}}' ] &&
  ok "beta-2's quota reaches deploymentproxy's config, alpha's default adds nothing" || fail "quota.deployments is $quota"
# fleet-seatrials#85: each deployment with an operator reads its tenant namespaces as its deploy account, a User.
readers=$(yq 'select(.kind == "ConfigMap") | .data."config.yaml" | from_yaml | .readers.deployments | to_json(0)' "$dp")
[ "$readers" = '{"alpha":[{"kind":"User","name":"alpha-deploy@example-project.iam.gserviceaccount.com"}],"beta-2":[{"kind":"User","name":"beta-deploy@example-project.iam.gserviceaccount.com"}]}' ] &&
  ok "each deployment's deploy account is its tenant namespaces' reader in deploymentproxy's config" || fail "readers.deployments is $readers"

# ci: every image by digest, gitlab-runner/pin.yaml's; the runners' RBAC in ci only; build jobs on the spot pool only.
ci=$work/out/20-ci.yaml
runner_pin=$here/gitlab-runner/pin.yaml
images=$(yq ea '[select(.kind == "Deployment") | .spec.template.spec | (.containers + (.initContainers // []))[] | .image] | unique | join(" ")' "$ci")
[ "$images" = "$(yq '.runner' "$runner_pin")" ] && [[ $images == *@sha256:* ]] &&
  ok "the runners run the pinned runner image, by digest: $images" || fail "the runners' images are [$images]"
runner_cfg() { R=$1 yq 'select(.kind == "ConfigMap" and .metadata.name == "gitlab-runner-" + strenv(R)) | .data."config.template.toml"' "$ci" |
  yq -p toml ".runners[0] | $2"; }
runner_toml() { runner_cfg "$1" ".kubernetes | $2"; }
jobs=$(for r in build build-light build-report control infra kick manager nightly; do runner_toml $r '.image + " " + .helper_image'; done | sort -u)
# The job image is ghcr.io's, pulled through tacplus-dev/cloud's pull-through cache of it (#81, cloud#134): the same
# path and digest under the cache, so a job pod never pulls it from ghcr.io, through the Cloud NAT.
cache=$(yq '.ghcr_cache' "$runner_pin") job=$(yq '.job' "$runner_pin")
[ "$cache" = us-central1-docker.pkg.dev/tacplus-dev/ghcr ] && [[ $job == ghcr.io/* ]] &&
  ok "pin.yaml's job image is ghcr.io's, and ghcr_cache tacplus-dev/cloud's cache of it" || fail "pin.yaml's ghcr_cache [$cache], job [$job]"
[ "$jobs" = "$cache/${job#ghcr.io/} $(yq '.helper' "$runner_pin")" ] &&
  ok "every runner's jobs default to the pinned job image through the ghcr.io cache, with the pinned helper, by digest" || fail "the jobs' images are [$jobs]"
! grep -nE '^[[:space:]]*(- )?(image|helper_image)[[:space:]]*[:=]' "$ci" | grep -q 'ghcr\.io/' && ok "no image in ci's render is pulled from ghcr.io" ||
  fail "ci's render pulls from ghcr.io: $(grep -nE '^[[:space:]]*(- )?(image|helper_image)[[:space:]]*[:=]' "$ci" | grep 'ghcr\.io/' | head -3)"
# The images the pipelines name themselves, rewritten in ci by the MutatingAdmissionPolicy ci-ghcr-cache to the same
# cache (#88; tests/admission_test.sh runs it on an API server), ci's alone.
map=$(yq 'select(.kind == "MutatingAdmissionPolicy" and .metadata.name == "ci-ghcr-cache") | .spec.mutations[0].applyConfiguration.expression' "$ci")
[ "$(grep -o '"[^"]*/" + c.image.substring(8)' <<< "$map" | sort -u)" = "\"$cache/\" + c.image.substring(8)" ] &&
  [ "$(yq 'select(.kind == "MutatingAdmissionPolicyBinding") | .spec.policyName + " " + .spec.matchResources.namespaceSelector.matchLabels."kubernetes.io/metadata.name"' "$ci")" = "ci-ghcr-cache ci" ] &&
  ok "ci's pods' ghcr.io images are rewritten to pin.yaml's ghcr_cache, in ci alone" || fail "ci-ghcr-cache: [$map]"
! grep -qiE 'image.*:latest|latest@' "$ci" && ok "nothing in ci's render names latest" || fail "ci's render names latest"
[ "$(yq ea '[select(.kind == "ClusterRole" or .kind == "ClusterRoleBinding")] | length' "$ci")" = 0 ] &&
  [ "$(yq ea '[select(.kind == "Role" or .kind == "RoleBinding") | .metadata.namespace] | unique | join(" ")' "$ci")" = ci ] &&
  [ "$(yq ea '[select(.kind == "RoleBinding") | .roleRef.kind] | unique | join(" ")' "$ci")" = Role ] &&
  ok "the runners' accounts hold Roles in ci only, no cluster RBAC" || fail "ci's RBAC: $(yq -N 'select(.kind | test("Role")) | .kind + " " + (.metadata.namespace // "")' "$ci")"
for r in build build-report nightly; do
  [ "$(runner_toml $r '.node_selector.spot + " " + .node_tolerations."spot=true"')" = "true NoSchedule" ] &&
    ok "$r jobs select and tolerate the tainted spot pool" || fail "$r jobs' placement"
done
# The report builds' runner (#42; tacplus-dev/looper#209): build's jobs as they are (the spot pool, the security
# context, the defaults and ceilings), but at the PriorityClass build-report, so a land's build preempts them.
[ "$(runner_toml build-report 'del(.priority_class_name, .pod_labels) | to_json(0)')" = "$(runner_toml build 'del(.priority_class_name, .pod_labels) | to_json(0)')" ] &&
  [ "$(runner_toml build-report '.priority_class_name + " " + .pod_labels."tacplus.dev/ci-runner"')" = "build-report build-report" ] &&
  [ "$(runner_cfg build-report 'del(.kubernetes) | to_json(0)')" = "$(runner_cfg build 'del(.kubernetes) | to_json(0)')" ] &&
  ok "build-report's jobs are build's, at the PriorityClass build-report" ||
  fail "build-report's jobs differ from build's: $(diff <(runner_cfg build-report '.') <(runner_cfg build '.'))"
# The nightly's runner (#46; tacplus-dev/looper#220): build's jobs as they are too (a nightly's CodeQL asks build's
# ceilings, 3500m and 12Gi, tacplus-dev/looper#189), at the PriorityClass build-nightly, so it preempts a report build
# and a land's build preempts it; a land's build's at the PriorityClass build.
[ "$(runner_toml nightly 'del(.priority_class_name, .pod_labels) | to_json(0)')" = "$(runner_toml build 'del(.priority_class_name, .pod_labels) | to_json(0)')" ] &&
  [ "$(runner_toml nightly '.priority_class_name + " " + .pod_labels."tacplus.dev/ci-runner"')" = "build-nightly nightly" ] &&
  [ "$(runner_toml build '.priority_class_name')" = build ] &&
  [ "$(runner_cfg nightly 'del(.kubernetes) | to_json(0)')" = "$(runner_cfg build 'del(.kubernetes) | to_json(0)')" ] &&
  ok "the nightly's jobs are build's, at the PriorityClass build-nightly; build's at build" ||
  fail "the nightly's jobs differ from build's: $(diff <(runner_cfg nightly '.') <(runner_cfg build '.'))"
for r in build-light control infra kick manager; do
  [ "$(runner_toml $r '[(.node_selector // {}) | keys[], (.node_tolerations // {}) | keys[]] | map(select(test("spot"))) | length')" = 0 ] &&
    [ "$(runner_toml $r '.affinity.node_affinity.required_during_scheduling_ignored_during_execution.node_selector_terms[0].match_expressions[] | select(.key == "spot") | .operator + " " + .values[0]')" = "NotIn true" ] &&
    [ "$(runner_toml $r '.automount_service_account_token')" = false ] &&
    ok "$r jobs never tolerate the spot taint, refuse a spot node, and get no service account token" || fail "$r jobs' placement or token"
done
# The looper pool (#47; tacplus-dev/cloud#95): control's, infra's and manager's (#60) jobs alone tolerate its taint,
# and prefer the normal pool, so they fill the normal nodes first and only their overflow scales it up from 0; a node
# from 0 takes minutes, so they wait 15 for their pod (#68: infra's too, cloud#114).
for r in control infra manager; do
  [ "$(runner_toml $r '.node_tolerations."looper=true"')" = NoSchedule ] &&
    [ "$(runner_toml $r '.affinity.node_affinity.preferred_during_scheduling_ignored_during_execution[] | select(.preference.match_expressions | any_c(.key == "looper" and .operator == "NotIn" and .values[0] == "true")) | .weight')" = 100 ] &&
    [ "$(runner_toml $r '.poll_timeout')" = 900 ] &&
    ok "$r jobs tolerate the looper taint, prefer the normal pool and wait 900s for a node" || fail "$r jobs' placement on the looper pool"
done
for r in build build-light build-report kick nightly; do
  [ "$(runner_toml $r '[(.node_selector // {}) | keys[], (.node_tolerations // {}) | keys[]] | map(select(test("looper"))) | length')" = 0 ] &&
    ok "$r jobs never tolerate the looper taint" || fail "$r jobs tolerate the looper taint"
done
[ "$(yq ea '[select(.kind == "Deployment") | .spec.template.spec.tolerations[]? | select(.key == "looper")] | length' "$ci")" = 0 ] &&
  ok "no runner manager tolerates the looper taint" || fail "a runner manager tolerates the looper taint"
# A job runs as a user with no home in the job image (uid 1000), so each runner gives it HOME on an emptyDir of its
# own, writable and there before the script runs (#20: git config --global wrote //.gitconfig).
for r in build build-light build-report control infra kick manager nightly; do
  home=$(runner_cfg $r '(.environment // [])[] | select(test("^HOME=")) | sub("^HOME="; "")')
  [ -n "$home" ] && [ "$home" != / ] &&
    [ "$(H=$home runner_toml $r '[(.volumes.empty_dir // [])[] | select(.mount_path == strenv(H))] | length')" = 1 ] &&
    ok "$r jobs have HOME=$home, an emptyDir" || fail "$r jobs' HOME is [$home], or no emptyDir is mounted there"
done
# Each runner's own container has a CPU limit (#34: KSV-0011), the chart's resources value, gitlab-runner/values.yaml's.
for r in build build-light build-report control infra kick manager nightly; do
  cpu=$(R=$r yq 'select(.kind == "Deployment" and .metadata.name == "gitlab-runner-" + strenv(R)) | .spec.template.spec.containers[0].resources.limits.cpu' "$ci")
  [ "$cpu" = 500m ] && ok "$r's runner has its CPU limited to 500m" || fail "$r's runner's CPU limit is [$cpu]"
done
# Each runner's own container has a read-only root filesystem (#29: KSV-0014); where GitLab Runner writes, /tmp (each
# job's log buffer: without it every job failed at once, #37), its home (its working directory) and its config under
# it, is an emptyDir.
pod() { R=$r yq "select(.kind == \"Deployment\" and .metadata.name == \"gitlab-runner-\" + strenv(R)) | .spec.template.spec | $1" "$ci"; }
emptydir() { local v; v=$(pod ".containers[0].volumeMounts[] | select(.mountPath == \"$1\") | .name")
  [ -n "$v" ] && [ "$(pod ".volumes[] | select(.name == \"$v\" and has(\"emptyDir\")) | .name")" = "$v" ] && echo 1 || echo 0; }
for r in build build-light build-report control infra kick manager nightly; do
  [ "$(pod '.containers[0].securityContext.readOnlyRootFilesystem')" = true ] &&
    [ "$(emptydir /tmp)" = 1 ] && [ "$(emptydir /home/gitlab-runner)" = 1 ] &&
    [ "$(emptydir /home/gitlab-runner/.gitlab-runner)" = 1 ] &&
    ok "$r's runner has a read-only root filesystem, /tmp, its home and config on emptyDirs" ||
    fail "$r's runner: readOnlyRootFilesystem [$(pod '.containers[0].securityContext.readOnlyRootFilesystem')], /tmp [$(emptydir /tmp)], home [$(emptydir /home/gitlab-runner)], config [$(emptydir /home/gitlab-runner/.gitlab-runner)]"
done
[ "$(yq ea '[select(.kind == "Deployment") | .spec.template.metadata.annotations."tacplus.dev/runner-token"] | join(" ")' "$ci")" = \
  "$(for r in build-light build-report build control infra kick manager nightly; do yq '.tacplus.token' "$here/gitlab-runner/runners/$r.yaml"; done | paste -sd ' ')" ] &&
  ok "each runner's pods name its token's Secret Manager version" || fail "the runners' token versions"
# A new token version is a new pod template, so the apply rolls that runner's pods onto it, and no other's (#58).
rm -rf "$work/runners" "$work/rotated" && cp -R "$here/gitlab-runner/runners" "$work/runners" &&
  yq -i '.tacplus.token = "projects/tacplus-dev/secrets/gitlab-runner-build-light/versions/2"' "$work/runners/build-light.yaml"
if RUNNERS=$work/runners "$here/render.sh" "$fixtures/deployments.yaml" "$work/rotated" > "$work/log" 2>&1; then
  template() { R=$2 yq 'select(.kind == "Deployment" and .metadata.name == "gitlab-runner-" + strenv(R)) | .spec.template' "$1/20-ci.yaml"; }
  [ "$(template "$work/rotated" build-light | yq '.metadata.annotations."tacplus.dev/runner-token"')" = \
    projects/tacplus-dev/secrets/gitlab-runner-build-light/versions/2 ] &&
    [ "$(template "$work/rotated" build-light | yq 'del(.metadata.annotations."tacplus.dev/runner-token")')" = \
      "$(template "$work/out" build-light | yq 'del(.metadata.annotations."tacplus.dev/runner-token")')" ] &&
    [ "$(template "$work/rotated" control)" = "$(template "$work/out" control)" ] &&
    ok "a new token version is a new pod template annotation, that runner's alone" ||
    fail "a new token version: build-light's pods name [$(template "$work/rotated" build-light | yq '.metadata.annotations."tacplus.dev/runner-token"')]"
else
  fail "render.sh failed on a new token version: $(cat "$work/log")"
fi
# The infra runner (#25): the cloud, cluster and deploy pipelines' tags, nothing else, protected refs only; the other
# two neither protected nor holding one of its tags. Its pods say so (the hub registers it as its file says).
annotation() { R=$1 A=$2 yq 'select(.kind == "Deployment" and .metadata.name == "gitlab-runner-" + strenv(R)) | .spec.template.metadata.annotations[("tacplus.dev/" + strenv(A))] // ""' "$ci"; }
[ "$(annotation infra runner-tags)" = "cloud,cluster,deploy" ] && [ "$(annotation infra runner-protected)" = true ] &&
  ok "infra's pods name its tags cloud, cluster, deploy, and that it is protected refs only" ||
  fail "infra's pods: tags [$(annotation infra runner-tags)], protected [$(annotation infra runner-protected)]"
[ "$(annotation build runner-protected) $(annotation build-light runner-protected) $(annotation build-report runner-protected) $(annotation control runner-protected) $(annotation kick runner-protected) $(annotation manager runner-protected) $(annotation nightly runner-protected)" = "false false false false false false false" ] &&
  ! [[ ",$(annotation build runner-tags),$(annotation build-light runner-tags),$(annotation build-report runner-tags),$(annotation control runner-tags),$(annotation kick runner-tags),$(annotation manager runner-tags),$(annotation nightly runner-tags)," =~ ,(cloud|cluster|deploy), ]] &&
  ok "build, build-light, build-report, control, kick, manager and nightly are not protected and hold none of infra's tags" ||
  fail "build [$(annotation build runner-tags), protected $(annotation build runner-protected)], build-light [$(annotation build-light runner-tags), protected $(annotation build-light runner-protected)], build-report [$(annotation build-report runner-tags), protected $(annotation build-report runner-protected)], control [$(annotation control runner-tags), protected $(annotation control runner-protected)], kick [$(annotation kick runner-tags), protected $(annotation kick runner-protected)], manager [$(annotation manager runner-tags), protected $(annotation manager runner-protected)], nightly [$(annotation nightly runner-tags), protected $(annotation nightly runner-protected)]"
# The report builds' runner (#42): arm64 and build-report, never build (GitLab would give it a land's build's jobs too),
# so tacplus-dev/build's report builds (BUILD_REPORT_TAGS) reach it and a land's (arm64, build) never does.
[ "$(annotation build-report runner-tags)" = "arm64,build-report" ] && [ "$(annotation build runner-tags)" = "arm64,build" ] &&
  ok "build-report's pods name its tags arm64, build-report; build's arm64, build" ||
  fail "build-report's tags [$(annotation build-report runner-tags)], build's [$(annotation build runner-tags)]"
# The nightly's runner (#46): arm64 and build-nightly, never build, so tacplus-dev/build's nightly (BUILD_NIGHTLY_TAGS)
# reaches it and a land's never does.
[ "$(annotation nightly runner-tags)" = "arm64,build-nightly" ] &&
  ok "nightly's pods name its tags arm64, build-nightly" || fail "nightly's tags [$(annotation nightly runner-tags)]"
# The kick runner (#36): the looper's kicker and plan (.control, tagged arm64, kick) on a runner of their own, so they
# never wait behind the reports filling control: arm64 and kick, never control (GitLab would give it the reports too).
[ "$(annotation kick runner-tags)" = "arm64,kick" ] && [ "$(annotation control runner-tags)" = "arm64,control" ] &&
  ok "kick's pods name its tags arm64, kick; control's arm64, control" ||
  fail "kick's tags [$(annotation kick runner-tags)], control's [$(annotation control runner-tags)]"
# A kick or a plan job asks little (#39: the looper's .control requests, tacplus-dev/looper#165): kick's defaults are
# 50m and 256Mi.
[ "$(runner_toml kick '.cpu_request + " " + .memory_request')" = "50m 256Mi" ] &&
  ok "kick's jobs default to 50m and 256Mi, a kicker's or a plan's requests" ||
  fail "kick's jobs default to [$(runner_toml kick '.cpu_request + " " + .memory_request')]"
# The manager runner (#60): the looper's managers (.manager, tagged arm64, manager: tacplus-dev/looper#236) on a runner
# of their own, so they never wait behind the reports filling control: arm64 and manager, never control (GitLab would
# give it the reports too). Its jobs default to a manager's requests (250m and 256Mi: tacplus-dev/looper#229) and set
# no PriorityClass (0), so infra's and kick's never preempt them.
[ "$(annotation manager runner-tags)" = "arm64,manager" ] &&
  [ "$(runner_toml manager '.cpu_request + " " + .memory_request + " " + (.priority_class_name // "none")')" = "250m 256Mi none" ] &&
  ok "manager's pods name its tags arm64, manager; its jobs default to 250m and 256Mi, at no PriorityClass" ||
  fail "manager's tags [$(annotation manager runner-tags)], its jobs [$(runner_toml manager '.cpu_request + " " + .memory_request + " " + (.priority_class_name // "none")')]"
# The light builds' runner (#51; tacplus-dev/cloud#100): tacplus-dev/build's pending, plan and reports (arm64,
# build-light) on the normal pool, on slots of their own, so they never wait behind the gates and security jobs holding
# build's; arm64 and build-light, never build (GitLab would give it those jobs too, off the spot pool). Each asks what
# a kick does: 50m and 256Mi.
[ "$(annotation build-light runner-tags)" = "arm64,build-light" ] &&
  [ "$(runner_toml build-light '.cpu_request + " " + .memory_request + " " + .memory_limit')" = "50m 256Mi 2Gi" ] &&
  ok "build-light's pods name its tags arm64, build-light; its jobs default to 50m and 256Mi, limited to 2Gi" ||
  fail "build-light's tags [$(annotation build-light runner-tags)], its jobs' defaults [$(runner_toml build-light '.cpu_request + " " + .memory_request + " " + .memory_limit')]"
# The runner managers first (#39): a manager that cannot schedule takes its whole runner down, so each runs at the
# PriorityClass ci-runner-manager, above the jobs' pods (0, none set but build-report's and control's), preempting them; never the
# cluster's default.
pclass() { N=$1 yq 'select(.kind == "PriorityClass" and .metadata.name == strenv(N)) | (.value | tostring) + " " + .preemptionPolicy + " " + (.globalDefault // false | tostring)' "$ci"; }
[ "$(yq ea '[select(.kind == "PriorityClass") | .metadata.name] | join(" ")' "$ci")" = "ci-runner-manager build build-nightly build-report control-job" ] &&
  [ "$(pclass ci-runner-manager)" = "1000000 PreemptLowerPriority false" ] &&
  ok "the PriorityClass ci-runner-manager, above the jobs, preempting them, not the cluster's default" ||
  fail "the PriorityClasses: $(yq -o=json -I=0 'select(.kind == "PriorityClass")' "$ci")"
# The report builds' jobs (#42; tacplus-dev/looper#209): a land's build (0, build's jobs set none) preempts them when the
# spot pool is full, so it never waits ~55 minutes for a report build to end; they preempt nothing themselves, and stay
# at or above the cluster autoscaler's expendable cutoff (-10), so they still scale the spot pool up.
[ "$(pclass build-report)" = "-1 Never false" ] &&
  ok "the PriorityClass build-report, below a land's build's jobs (0), never preempting, not expendable, not the default" ||
  fail "the PriorityClass build-report: [$(pclass build-report)]"
# The spot pool's order (#46): a land's build (build, 1) preempts the nightly (build-nightly, 0), which preempts the
# report builds (build-report, -1): a nightly security job evicts a report build instead of waiting past poll_timeout
# (2026-11-21/22: 10 of 31 repositories' nightly published nothing), and never delays a land. Not the default.
[ "$(pclass build)" = "1 PreemptLowerPriority false" ] && [ "$(pclass build-nightly)" = "0 PreemptLowerPriority false" ] &&
  ok "the PriorityClasses build (1) and build-nightly (0), above build-report, preempting, not the default" ||
  fail "the PriorityClasses build [$(pclass build)], build-nightly [$(pclass build-nightly)]"
# control's jobs (#49): infra's and kick's (0, theirs set none) preempt them when the normal pool is full of them, so a
# cloud or cluster apply never waits Pending behind the looper's reports (cloud's pipelines 3100887560 and 3101379440,
# 2026-11-23); they preempt nothing themselves, below deploymentproxy's and the deployments' pods, and stay at or above
# the autoscaler's expendable cutoff, so they still scale the looper pool up.
[ "$(pclass control-job)" = "-1 Never false" ] &&
  ok "the PriorityClass control-job, below infra's and kick's jobs (0), never preempting, not expendable, not the default" ||
  fail "the PriorityClass control-job: [$(pclass control-job)]"
for r in build build-light build-report control infra kick manager nightly; do
  case $r in build|build-report) want=$r ;; nightly) want=build-nightly ;; control) want=control-job ;; *) want= ;; esac
  [ "$(pod '.priorityClassName')" = ci-runner-manager ] && [ "$(runner_toml $r '.priority_class_name // ""')" = "$want" ] &&
    ok "$r's runner runs at ci-runner-manager, its jobs at ${want:-none}" ||
    fail "$r's runner's priorityClassName [$(pod '.priorityClassName')], its jobs' [$(runner_toml $r '.priority_class_name // ""')]"
done
[ "$(yq '.tacplus.protected' "$here/gitlab-runner/runners/infra.yaml")" = true ] && ok "gitlab-runner/runners/infra.yaml says protected: true" || fail "infra.yaml's protected is [$(yq '.tacplus.protected' "$here/gitlab-runner/runners/infra.yaml")]"
! grep -q 'glrt-[A-Za-z0-9_]' "$ci" && [ "$(yq ea '[select(.kind == "Secret")] | length' "$ci")" = 0 ] &&
  ok "no token and no Secret in the render" || fail "the render holds a token or a Secret"

# The default quota adds nothing to the release's ConfigMap: alpha's reader is all it adds.
"$here/render.sh" "$fixtures/removed.yaml" "$work/removed" > "$work/log" 2>&1 || fail "render.sh failed on removed.yaml: $(cat "$work/log")"
diff <(yq 'select(.kind == "ConfigMap") | .data."config.yaml" |= (from_yaml | del(.readers.deployments.alpha) | to_yaml)' "$work/removed/00-deploymentproxy.yaml") \
     <(yq '.data."config.yaml" |= (from_yaml | to_yaml)' "$here/deploymentproxy/release/config/manager/configmap.yaml") >/dev/null &&
  [ "$(yq 'select(.kind == "ConfigMap") | .data."config.yaml" | from_yaml | .readers.deployments | keys | join(" ")' "$work/removed/00-deploymentproxy.yaml")" = alpha ] &&
  ok "with every quota the default, the ConfigMap is the release's and alpha's reader" || fail "the default quota changed the release's ConfigMap"

# A removed entry renders nothing for it, and the rest as before.
[ "$(ls "$work/removed" | tr '\n' ' ')" = "00-deploymentproxy.yaml 05-storage.yaml 06-kernel-tokenreview.yaml 10-deployment-alpha.yaml 20-ci.yaml " ] &&
  cmp -s "$work/removed/10-deployment-alpha.yaml" "$fixtures/out/10-deployment-alpha.yaml" &&
  ! grep -q beta "$work/removed/"* &&
  ok "a removed entry renders nothing for it" || fail "a removed entry: $(ls "$work/removed" | tr '\n' ' ')"

# The repository's own deployments.yaml renders and passes the policy.
if "$here/render.sh" "$here/deployments.yaml" "$work/real" > "$work/log" 2>&1 && "$here/ci/policy.sh" "$work/real" > "$work/policy" 2>&1; then
  ok "deployments.yaml renders and passes ci/policy.sh"
else
  fail "deployments.yaml: $(cat "$work/log" "$work/policy" 2>/dev/null)"
fi
ns=$(yq 'select(.kind == "Namespace") | .metadata.labels."tacplus.dev/deployment"' "$work/real/10-deployment-seatrials.yaml" 2>/dev/null)
[ "$ns" = seatrials ] && ok "seatrials: tac-seatrials labelled tacplus.dev/deployment=seatrials" || fail "seatrials' namespace label is [$ns]"
objects() { yq -N '.kind + " " + (.metadata.namespace // "") + " " + .metadata.name' "$1" 2>/dev/null | tr '\n' ','; }
# #59: a deployment with an operator has the operator's own Role in tac-<name> (the operator's chart renders none
# with `deployment` set), bound to its operator account there only; the deploy account reads its TenantNamespaces.
[ "$(objects "$work/real/10-deployment-seatrials.yaml")" = "Namespace  tac-seatrials,Role tac-seatrials deploymentproxy-tenantnamespaces,RoleBinding tac-seatrials deploymentproxy-tenantnamespaces,Role tac-seatrials deployment-operator,RoleBinding tac-seatrials deployment-operator,Role tac-seatrials fleet-deploy,RoleBinding tac-seatrials fleet-deploy,ClusterRoleBinding  tac-seatrials-kernel-tokenreview," ] &&
  [ "$(yq -o=json -I=0 'select(.kind == "RoleBinding" and .metadata.name == "deployment-operator") | .subjects' "$work/real/10-deployment-seatrials.yaml")" = '[{"kind":"ServiceAccount","name":"operator","namespace":"tac-seatrials"}]' ] &&
  ok "seatrials: the operator's Role, bound to tac-seatrials/operator" ||
  fail "seatrials renders: $(objects "$work/real/10-deployment-seatrials.yaml")"
# grants FILE ROLE: each group/resource/verb the Role ROLE grants in FILE, one per line, sorted.
grants() { R=$2 yq -N 'select(.kind == "Role" and .metadata.name == strenv(R)) | .rules[] | .apiGroups[] as $g | .resources[] as $r | .verbs[] as $v | $g + "/" + $r + " " + $v' "$1" | sort -u; }
for d in alpha beta-2; do
  f=$work/out/10-deployment-$d.yaml
  op=$(yq ".deployments[] | select(.name == \"$d\") | .operator" "$fixtures/deployments.yaml")
  [ "$(yq ea -o=json -I=0 '[select(.kind == "RoleBinding" and .metadata.name == "deployment-operator")] | .[] | [.roleRef.kind, .roleRef.name, .subjects]' "$f")" = "[\"Role\",\"deployment-operator\",[{\"kind\":\"ServiceAccount\",\"name\":\"$op\",\"namespace\":\"tac-$d\"}]]" ] &&
    ok "$d: the operator's Role bound to tac-$d/$op" || fail "$d: the operator's binding: $(yq 'select(.metadata.name == "deployment-operator")' "$f")"
  # The chart's Role (operator helm/templates/role.yaml): the fleet's chart's objects, helm's Secrets, its Roles,
  # pods read and deleted, leases, events written; nothing the deploy account does not hold itself.
  [ "$(grants "$f" deployment-operator | wc -l)" -gt 0 ] &&
    [ -z "$(comm -23 <(grants "$f" deployment-operator) <(grants "$f" fleet-deploy))" ] &&
    grants "$f" deployment-operator | grep -qx 'rbac.authorization.k8s.io/roles create' &&
    grants "$f" deployment-operator | grep -qx '/secrets update' &&
    ! grants "$f" deployment-operator | grep -q tenantnamespaces &&
    ok "$d: the operator's Role is within fleet-deploy" ||
    fail "$d: the operator's Role grants beyond fleet-deploy: $(comm -23 <(grants "$f" deployment-operator) <(grants "$f" fleet-deploy) | tr '\n' ',')"
  [ "$(grants "$f" fleet-deploy | grep tenantnamespaces | tr '\n' ',')" = "deploymentproxy.tacplus.dev/tenantnamespaces get,deploymentproxy.tacplus.dev/tenantnamespaces list,deploymentproxy.tacplus.dev/tenantnamespaces watch," ] &&
    ok "$d: the deploy account reads its TenantNamespaces, and only reads them" ||
    fail "$d: fleet-deploy on tenantnamespaces: $(grants "$f" fleet-deploy | grep tenantnamespaces | tr '\n' ',')"
done
[ "$(objects "$work/real/10-deployment-test-idp.yaml")" = "Namespace  tac-test-idp,Role tac-test-idp fleet-deploy,RoleBinding tac-test-idp fleet-deploy,ClusterRoleBinding  tac-test-idp-kernel-tokenreview," ] &&
  [ "$(yq 'select(.kind == "RoleBinding") | .subjects[0].name' "$work/real/10-deployment-test-idp.yaml")" = test-idp-deploy@tacplus-dev.iam.gserviceaccount.com ] &&
  ok "test-idp: its namespace, the deploy Role, bound to test-idp-deploy, and its kernel's TokenReview binding only" ||
  fail "test-idp renders: $(objects "$work/real/10-deployment-test-idp.yaml")"

# Kernel's TokenReview right (#67): one ClusterRole of this repository's, creating tokenreviews and nothing else (not
# system:auth-delegator, which also grants subjectaccessreviews), and per deployment one ClusterRoleBinding named for
# it, its only subject tac-<name>'s service account kernel (the operator renders neither: tacplus-dev/operator#3).
tr=$work/out/06-kernel-tokenreview.yaml
[ "$(yq ea -o=json -I=0 '[.] | map({"kind": .kind, "name": .metadata.name, "rules": .rules})' "$tr")" = \
  '[{"kind":"ClusterRole","name":"kernel-tokenreview","rules":[{"apiGroups":["authentication.k8s.io"],"resources":["tokenreviews"],"verbs":["create"]}]}]' ] &&
  ok "kernel's TokenReview ClusterRole creates tokenreviews, and nothing else" || fail "06-kernel-tokenreview.yaml: $(cat "$tr")"
for d in alpha beta-2; do
  [ "$(yq ea -o=json -I=0 '[select(.kind == "ClusterRoleBinding")] | map([.metadata.name, .metadata.labels."tacplus.dev/deployment", .roleRef, .subjects])' "$work/out/10-deployment-$d.yaml")" = \
    "[[\"tac-$d-kernel-tokenreview\",\"$d\",{\"apiGroup\":\"rbac.authorization.k8s.io\",\"kind\":\"ClusterRole\",\"name\":\"kernel-tokenreview\"},[{\"kind\":\"ServiceAccount\",\"name\":\"kernel\",\"namespace\":\"tac-$d\"}]]]" ] &&
    ok "$d: kernel-tokenreview bound to tac-$d/kernel alone" || fail "$d: the ClusterRoleBindings: $(yq 'select(.kind == "ClusterRoleBinding")' "$work/out/10-deployment-$d.yaml")"
done
! cat "$work/out"/*.yaml "$work/real"/*.yaml | grep -v '^ *#' | grep -q -e system:auth-delegator -e subjectaccessreviews &&
  ok "no render names system:auth-delegator or subjectaccessreviews" || fail "a render names system:auth-delegator or subjectaccessreviews"

# A deployment without an operator: its namespace and the deploy account's Role only, no deploymentproxy Role nor
# operator binding; the rest of it as with one, and it passes ci/policy.sh.
if "$here/render.sh" "$fixtures/no-operator.yaml" "$work/no-operator" > "$work/log" 2>&1; then
  g=$work/no-operator/10-deployment-gamma.yaml
  [ "$(objects "$g")" = "Namespace  tac-gamma,Role tac-gamma fleet-deploy,RoleBinding tac-gamma fleet-deploy,ClusterRoleBinding  tac-gamma-kernel-tokenreview," ] &&
    ! grep -q -e deployment-operator -e deploymentproxy-tenantnamespaces "$g" &&
    diff <(yq 'select(.kind != "Namespace")' "$g") \
         <(yq 'select(.metadata.name == "fleet-deploy" or .kind == "ClusterRoleBinding")' "$fixtures/out/10-deployment-alpha.yaml" | sed 's/tac-alpha/tac-gamma/g; s/alpha-deploy/gamma-deploy/; s/deployment: alpha$/deployment: gamma/') >/dev/null &&
    ok "no operator: the namespace, the deploy Role and kernel's TokenReview binding only" || fail "no operator renders: $(objects "$g")"
  diff <(yq 'select(.kind == "ConfigMap")' "$work/no-operator/00-deploymentproxy.yaml") \
       <(yq '.' "$here/deploymentproxy/release/config/manager/configmap.yaml") >/dev/null &&
    ok "no operator, the default quota: no reader, the ConfigMap is the release's" || fail "no operator: the ConfigMap is not the release's"
  "$here/ci/policy.sh" "$work/no-operator" > "$work/policy" 2>&1 &&
    ok "no operator: passes ci/policy.sh" || fail "no operator: ci/policy.sh: $(cat "$work/policy")"
else
  fail "render.sh failed on no-operator.yaml: $(cat "$work/log")"
fi

# A release file that does not match its checksum is refused.
cp -R "$here/." "$work/tree" 2>/dev/null; rm -rf "$work/tree/out"
echo "# edited" >> "$work/tree/deploymentproxy/release/config/rbac/cluster_role.yaml"
if "$work/tree/render.sh" "$fixtures/deployments.yaml" "$work/edited" > "$work/log" 2>&1; then
  fail "a release file edited by hand rendered"
else
  grep -q 'SHA256SUMS' "$work/log" && ok "a release file edited by hand is refused" || fail "the refusal says: $(cat "$work/log")"
fi

# A chart file edited by hand is refused.
cp -R "$here/." "$work/tree2" 2>/dev/null; rm -rf "$work/tree2/out"
echo "# edited" >> "$work/tree2/gitlab-runner/release/templates/deployment.yaml"
if "$work/tree2/render.sh" "$fixtures/deployments.yaml" "$work/edited2" > "$work/log" 2>&1; then
  fail "a chart file edited by hand rendered"
else
  grep -q 'gitlab-runner/release does not match its SHA256SUMS' "$work/log" && ok "a chart file edited by hand is refused" || fail "the refusal says: $(cat "$work/log")"
fi

# refused_runner NAME YQ WANT: render.sh refuses the build runner's file changed by YQ, saying WANT.
refused_runner() {
  rm -rf "$work/runners" "$work/bad" && cp -R "$here/gitlab-runner/runners" "$work/runners"
  yq -i "$2" "$work/runners/build.yaml"
  if RUNNERS=$work/runners "$here/render.sh" "$fixtures/deployments.yaml" "$work/bad" > "$work/log" 2>&1; then
    fail "runner: $1: rendered"
  elif ! grep -q -- "$3" "$work/log"; then
    fail "runner: $1: the refusal does not say [$3]: $(cat "$work/log")"
  else
    ok "refused: a runner with $1"
  fi
}
refused_runner "its token by latest" '.tacplus.token = "projects/tacplus-dev/secrets/gitlab-runner-build/versions/latest"' "never latest"
refused_runner "no token" 'del(.tacplus.token)' "tacplus.token \[\] is not a Secret Manager version"
refused_runner "no tags" '.tacplus.tags = []' "tacplus.tags is not a list"
refused_runner "protected that is not a boolean" '.tacplus.protected = "yes"' "tacplus.protected \[yes\] is not true or false"
refused_runner "its own security context" '.securityContext.privileged = true' "sets securityContext, which only gitlab-runner/values.yaml sets"
refused_runner "its own RBAC" '.rbac.clusterWideAccess = true' "sets rbac, which only"
refused_runner "its own image" '.runners.image = "alpine"' "sets runners.image, which only"
refused_runner "no config" 'del(.runners.config)' "no runners.config"

# The normal pool's room (#36): control's concurrent is what gitlab-runner/pool.yaml leaves for its jobs' pods (their
# default requests, job and helper) once the reserve, every runner manager, deploymentproxy and infra's jobs at its
# full concurrent are counted, and kick's (#36: the kicker and the plan, never queued behind control's reports) and
# build-light's (#51), CPU and memory both; never a fixed number.
concurrent() { R=$1 yq 'select(.kind == "ConfigMap" and .metadata.name == "gitlab-runner-" + strenv(R)) | .data."config.toml"' "$2" |
  sed -n 's/^ *concurrent = //p'; }
# 3 x 1930m - 1200m - 8 x 50m (runner managers, build-report's since #42, build-light's since #51, nightly's since #46,
# manager's since #60) - 50m (deploymentproxy) - 4 x 550m (infra) - 2 x 100m (kick) - 4 x 100m (build-light) = 1340m
# (#39, #42, #51, #46, #60); memory 3 x 6144Mi - 3Gi - 8 x 128Mi - 64Mi - 4 x 1088Mi - 2 x 320Mi - 4 x 320Mi = 8000Mi.
# The spot pool's runners (build, build-report, nightly) take nothing of it but their managers. manager's jobs (#60:
# 8, at 300m and 320Mi with the helper) come next: 4 in the normal pool's room (1200m, 1280Mi; 140m and 6720Mi left),
# the other 4 in the looper pool's (#47), counted at its max nodes less their daemonsets: 2 x (1930m - 400m) = 3060m
# and 2 x (6144Mi - 1024Mi) = 10240Mi, 1860m and 8960Mi left. Control's jobs take the rest: 2000m for 10 pods of 200m
# (a report's 150m and the helper's 50m), 15680Mi for 27 of 576Mi.
[ "$(concurrent control "$ci")" = 10 ] && [ "$(concurrent infra "$ci")" = 4 ] && [ "$(concurrent kick "$ci")" = 2 ] &&
  [ "$(concurrent build-light "$ci")" = 4 ] && [ "$(concurrent build "$ci") $(concurrent build-report "$ci") $(concurrent nightly "$ci")" = "8 8 4" ] &&
  [ "$(concurrent manager "$ci")" = 8 ] &&
  grep -q '^# The runner control .*concurrent 10, the normal pool.s room and the looper pool.s' "$ci" &&
  grep -q "^# The runner manager .*concurrent 8, 4 of them in the normal pool's room and 4 in the looper pool's at its max nodes" "$ci" &&
  ! grep -q "^# The runner infra .*of them in the normal pool's room" "$ci" &&
  ok "manager's concurrent is its own (8), 4 in the normal pool's room and 4 in the looper pool's; control's the rest of both pools' room (10); infra's (on the normal pool alone), kick's, build-light's, build's, build-report's and nightly's their own (4, 2, 4, 8, 8, 4)" ||
  fail "concurrent: control [$(concurrent control "$ci")], manager [$(concurrent manager "$ci")], infra [$(concurrent infra "$ci")], kick [$(concurrent kick "$ci")], build-light [$(concurrent build-light "$ci")], build [$(concurrent build "$ci")], build-report [$(concurrent build-report "$ci")], nightly [$(concurrent nightly "$ci")]"
# pooled NAME YQ WANT [MANAGER]: control's concurrent with gitlab-runner/pool.yaml changed by YQ (and
# gitlab-runner/runners/manager.yaml by MANAGER) is WANT, or render.sh refuses it saying WANT.
pooled() {
  rm -rf "$work/bad" "$work/runners" && yq "$2" "$here/gitlab-runner/pool.yaml" > "$work/pool.yaml"
  cp -R "$here/gitlab-runner/runners" "$work/runners" && yq -i "${4:-.}" "$work/runners/manager.yaml"
  if RUNNERS=$work/runners POOL=$work/pool.yaml "$here/render.sh" "$fixtures/deployments.yaml" "$work/bad" > "$work/log" 2>&1; then
    [ "$(concurrent control "$work/bad/20-ci.yaml")" = "$3" ] && ok "pool: $1: control's concurrent is $3" ||
      fail "pool: $1: control's concurrent is [$(concurrent control "$work/bad/20-ci.yaml")], not $3"
  else
    grep -q -- "$3" "$work/log" && ok "pool: refused: $1" || fail "pool: $1: $(cat "$work/log")"
  fi
}
# The normal pool alone (no looper pool), one manager (300m, 320Mi): 1340m - 300m = 1040m, 5 pods; on two nodes with a
# 100m reserve, 210m, 1; memory 8000Mi - 320Mi = 7680Mi, 13 pods, and on 4Gi nodes 1536Mi, 2; with an 800m reserve,
# 1440m, 7; with a 2200m reserve, 40m, none.
pooled "the normal pool alone, one manager" 'del(.looper)' 5 '.concurrent = 1'
pooled "two nodes, CPU the bound" '.nodes = 2 | .reserved.cpu = "100m" | del(.looper)' 1 '.concurrent = 1'
pooled "4Gi nodes, memory the bound" '.allocatable.memory = "4Gi" | del(.looper)' 2 '.concurrent = 1'
pooled "a smaller reserve" '.reserved.cpu = "800m" | del(.looper)' 7 '.concurrent = 1'
pooled "no room for one job" '.reserved.cpu = "2200m" | del(.looper)' "the normal pool has no room for one job of control" '.concurrent = 1'
pooled "a quantity it cannot read" '.reserved.cpu = "1.5"' "gitlab-runner/pool.yaml: reserved.cpu \[1.5\] is not"
# The looper pool's room (#47): at one node, 1530m - 4 managers' 1200m = 330m and the normal pool's 140m, 2 pods; at
# four (cluster#61), 6120m - 1200m + 140m = 5060m, 25; the normal pool full, the looper pool's room for all 8 managers
# (40m + 3060m - 2400m, 3); 4Gi nodes and 5Gi of daemonsets, memory the bound: (576Mi + 2048Mi - 1280Mi) / 576Mi, 2.
pooled "the looper pool at one node" '.looper.max_nodes = 1' 2
pooled "the looper pool at four nodes" '.looper.max_nodes = 4' 25
pooled "the normal pool full, the looper pool's room" '.reserved.cpu = "2500m"' 3
pooled "the looper pool's daemonsets larger, memory the bound" '.allocatable.memory = "4Gi" | .looper.daemonsets.memory = "5Gi"' 2
# manager's jobs (#60), before control's: the normal pool holds 4 of the 8, and without the looper pool's room for
# the other 4 the render is refused, as it is beyond the two pools' room (15: 4 there and 11 x 300m > 3060m); 14 leave
# control 60m + 140m, 1; one manager leaves it 1040m + 3060m, 20; two at 4Gi each, one in each pool, leave 3840Mi +
# 6080Mi, memory the bound, 17.
pooled "the looper pool at 0 nodes" '.looper.max_nodes = 0' "runner manager: concurrent 8, but the normal pool holds 4 of its jobs (300m, 320Mi) and the looper pool at its max nodes not the other 4"
pooled "no looper pool" 'del(.looper)' "runner manager: concurrent 8, but the normal pool holds 4 of its jobs"
pooled "managers beyond the pools" '.' "runner manager: concurrent 15, but the normal pool holds 4 of its jobs" '.concurrent = 15'
pooled "14 managers" '.' 1 '.concurrent = 14'
pooled "one manager" '.' 20 '.concurrent = 1'
pooled "managers' memory the bound" '.' 17 '.concurrent = 2 | .runners.config |= sub("memory_request = \"256Mi\""; "memory_request = \"4Gi\"")'
pooled "the looper pool's nodes not a number" '.looper.max_nodes = "two"' "gitlab-runner/pool.yaml: looper.max_nodes \[two\] is not a number of nodes"
pooled "a looper quantity it cannot read" '.looper.daemonsets.cpu = "0.4"' "gitlab-runner/pool.yaml: looper.daemonsets.cpu \[0.4\] is not"
pooled "the looper pool's daemonsets beyond a node" '.looper.daemonsets.cpu = "2"' "gitlab-runner/pool.yaml: the looper pool's daemonsets ask more than a node's allocatable"
# Control's jobs not tolerating the looper taint never land there: the normal pool's room alone, beside one manager
# (1040m, 5).
rm -rf "$work/runners" "$work/bad" && cp -R "$here/gitlab-runner/runners" "$work/runners"
yq -i '.runners.config |= sub("\"looper=true\" = \"NoSchedule\"\n *", "")' "$work/runners/control.yaml"
yq -i '.concurrent = 1' "$work/runners/manager.yaml"
RUNNERS=$work/runners "$here/render.sh" "$fixtures/deployments.yaml" "$work/bad" > "$work/log" 2>&1 &&
  [ "$(concurrent control "$work/bad/20-ci.yaml")" = 5 ] &&
  ok "pool: control's jobs not tolerating the looper pool: its concurrent is the normal pool's room (5)" ||
  fail "pool: control's jobs not tolerating the looper pool: [$(concurrent control "$work/bad/20-ci.yaml" 2>/dev/null)] $(cat "$work/log")"
# manager's jobs not tolerating the looper taint are a normal-pool runner's, at their full concurrent: 8 x 300m beyond
# its 1340m.
rm -rf "$work/runners" "$work/bad" && cp -R "$here/gitlab-runner/runners" "$work/runners"
yq -i '.runners.config |= sub("\"looper=true\" = \"NoSchedule\"\n *", "")' "$work/runners/manager.yaml"
! RUNNERS=$work/runners "$here/render.sh" "$fixtures/deployments.yaml" "$work/bad" > "$work/log" 2>&1 &&
  grep -q "the normal pool has no room for its runners' jobs: -1060m CPU" "$work/log" &&
  ok "pool: refused: manager's jobs not tolerating the looper pool, beyond the normal pool" ||
  fail "pool: manager's jobs not tolerating the looper pool: $(cat "$work/log")"
# pool_runner NAME YQ WANT: render.sh refuses the runner files changed by YQ (on control.yaml, then infra.yaml), saying WANT.
pool_runner() {
  rm -rf "$work/runners" "$work/bad" && cp -R "$here/gitlab-runner/runners" "$work/runners"
  yq -i "$2" "$work/runners/control.yaml"; yq -i "$3" "$work/runners/infra.yaml"
  if RUNNERS=$work/runners "$here/render.sh" "$fixtures/deployments.yaml" "$work/bad" > "$work/log" 2>&1; then
    fail "pool: $1: rendered"
  else
    grep -q -- "$4" "$work/log" && ok "pool: refused: $1" || fail "pool: $1: the refusal does not say [$4]: $(cat "$work/log")"
  fi
}
pool_runner "two runners on the pool's room" '.' '.concurrent = "pool"' "runner infra: concurrent pool, as control: one runner only"
pool_runner "fixed runners overfilling the pool" '.concurrent = 8' '.concurrent = 9' "the normal pool has no room for its runners' jobs"

# The spot pool's room (#41): build's and build-report's concurrent, each, is gitlab-runner/spot-pool.yaml's max nodes
# times the jobs of its largest kind a node holds once its daemonsets are counted: their ceilings (3500m, 12Gi) and
# the helper's requests (100m, 128Mi), 3600m and 12416Mi, in (3920m - 300m) and (13600Mi - 1Gi) = 1 a node, 8 on 8. Per
# node, not the pool's sum: these pods are large beside a node. Each counts the whole pool: a land's build preempts a
# report build (#42), so the two never wait on each other's room.
[ "$(concurrent build "$ci") $(concurrent build-report "$ci")" = "8 8" ] &&
  grep -q '^# The runner build .*concurrent 8, the spot pool.s room at its max nodes (gitlab-runner/spot-pool.yaml)' "$ci" &&
  grep -q '^# The runner build-report .*concurrent 8, the spot pool.s room at its max nodes' "$ci" &&
  ok "build's and build-report's concurrent is the spot pool's room for their largest jobs, one a node (8, 8)" ||
  fail "concurrent: build [$(concurrent build "$ci")], build-report [$(concurrent build-report "$ci")]"
# spotted NAME YQ WANT: build's concurrent with gitlab-runner/spot-pool.yaml changed by YQ is WANT, or render.sh
# refuses it saying WANT.
spotted() {
  rm -rf "$work/bad" && yq "$2" "$here/gitlab-runner/spot-pool.yaml" > "$work/spot-pool.yaml"
  if SPOT_POOL=$work/spot-pool.yaml "$here/render.sh" "$fixtures/deployments.yaml" "$work/bad" > "$work/log" 2>&1; then
    [ "$(concurrent build "$work/bad/20-ci.yaml")" = "$3" ] && ok "spot pool: $1: build's concurrent is $3" ||
      fail "spot pool: $1: build's concurrent is [$(concurrent build "$work/bad/20-ci.yaml")], not $3"
  else
    grep -q -- "$3" "$work/log" && ok "spot pool: refused: $1" || fail "spot pool: $1: $(cat "$work/log")"
  fi
}
spotted "five nodes" '.max_nodes = 5' 5
spotted "fewer nodes than the nightly's fixed concurrent" '.max_nodes = 3' "runner nightly: concurrent 4, but the spot pool has room for 3 of its jobs"
spotted "larger nodes, CPU the bound: 11700m for 3, 63Gi for 5" '.allocatable.cpu = "12" | .allocatable.memory = "64Gi"' 24
spotted "larger nodes, memory the bound: 11700m for 3, 25Gi for 2" '.allocatable.cpu = "12" | .allocatable.memory = "26Gi"' 16
spotted "more nodes than GitLab's count" '.max_nodes = 120' 99
spotted "daemonsets leaving no room for one job" '.daemonsets.cpu = "400m"' "the spot pool's nodes have no room for one job of build-report (3600m, 12416Mi)"
spotted "no nodes" '.max_nodes = 0' "gitlab-runner/spot-pool.yaml: max_nodes \[0\] is not a number of nodes"
spotted "a quantity it cannot read" '.daemonsets.cpu = "0.3"' "gitlab-runner/spot-pool.yaml: daemonsets.cpu \[0.3\] is not"
# A runner without ceilings counts its default requests (1100m, 4224Mi): 3 a node by CPU, 2 by memory, 16; one with a
# fixed concurrent is held to the room.
rm -rf "$work/runners" "$work/bad" && cp -R "$here/gitlab-runner/runners" "$work/runners"
yq -i '.runners.config |= sub("\\n *(cpu|memory)_request_overwrite_max_allowed = \"[^\"]*\""; "")' "$work/runners/build.yaml"
RUNNERS=$work/runners "$here/render.sh" "$fixtures/deployments.yaml" "$work/bad" > "$work/log" 2>&1 &&
  [ "$(concurrent build "$work/bad/20-ci.yaml") $(concurrent build-report "$work/bad/20-ci.yaml")" = "16 8" ] &&
  ok "spot pool: build without ceilings: its defaults count, 16" ||
  fail "spot pool: build without ceilings: [$(concurrent build "$work/bad/20-ci.yaml" 2>/dev/null)] $(cat "$work/log")"
refused_runner "a fixed concurrent beyond the spot pool's room" '.concurrent = 9' "runner build: concurrent 9, but the spot pool has room for 8 of its jobs"
refused_runner "concurrent neither a number nor pool" '.concurrent = "many"' "concurrent is not 1 to 99, nor pool"

# refused NAME YAML WANT: render.sh refuses deployments.yaml YAML, saying WANT, and writes nothing.
refused() {
  printf '%s\n' "$2" > "$work/bad.yaml"
  rm -rf "$work/bad"
  if "$here/render.sh" "$work/bad.yaml" "$work/bad" > "$work/log" 2>&1; then
    fail "$1: rendered"
  elif ! grep -q -- "$3" "$work/log"; then
    fail "$1: the refusal does not say [$3]: $(cat "$work/log")"
  elif [ -e "$work/bad" ]; then
    fail "$1: refused, but wrote $work/bad"
  else
    ok "refused: $1"
  fi
}
entry() { # entry NAME [FIELD: VALUE...]: one entry, its fields overridden or added.
  local name=$1; shift
  printf '  - name: %s\n' "$name"
  local -A f=([deployAccount]=x-deploy@project-1.iam.gserviceaccount.com [operator]=operator [gitlabProject]=tacplus-dev/fleet-x [quota]='{}')
  local kv; for kv in "$@"; do f[${kv%%:*}]=${kv#*: }; done
  for k in "${!f[@]}"; do [ "${f[$k]}" = - ] || printf '    %s: %s\n' "$k" "${f[$k]}"; done
}
refused "a name of 17 characters" "deployments:
$(entry abcdefghijklmnopq)" "abcdefghijklmnopq"
refused "a name starting with a digit" "deployments:
$(entry 1abc)" "1abc"
refused "a name with an upper-case letter" "deployments:
$(entry Abc)" "Abc"
refused "a name with a dot" "deployments:
$(entry a.b)" "a.b"
refused "a duplicate name" "deployments:
$(entry dup)
$(entry dup)" "dup"
refused "no deploy account" "deployments:
$(entry x 'deployAccount: -')" "deployAccount"
refused "a deploy account that is not a Google service account" "deployments:
$(entry x 'deployAccount: someone@gmail.com')" "someone@gmail.com"
refused "an operator account that is not a name" "deployments:
$(entry x 'operator: Op/erator')" "Op/erator"
refused "an empty operator account" "deployments:
$(entry x 'operator: ""')" "operator \[\] is not a service account name"
refused "no GitLab project" "deployments:
$(entry x 'gitlabProject: -')" "gitlabProject"
refused "a quota that is not a map of strings" "deployments:
$(entry x 'quota: {pods: 20}')" "quota"
refused "an unknown field" "deployments:
$(entry x 'clusterAdmin: true')" "clusterAdmin"
refused "no deployments list" "deploy: []" "deployments"

[ "$failed" = 0 ] && echo "render_test: all passed" || { echo "render_test: failed"; exit 1; }
