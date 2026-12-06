# State: cluster

Overwritten to stay current (loopers and agents). Last updated: 2026-12-02 by the looper (#83).

- **Version / line:** unreleased (main); no tacplus floor (shell and yq, no tacplus build). CI image
  `ghcr.io/tacplus-dev/tacplus/build:2.6` (#12; tacplus' latest line); `build.lock` and `gitlab-runner/pin.yaml`'s
  `job:` pin its rebuild 20261130-d295f75 by that dated tag (#85; 20261129-d295f75 since #76, 20261128-336b3fa since #71, 20261128-7319ce5 since #69, 20261126-57a6521 since #66), never the moving `build:2.6` (#54).
  The runners run `job:` through tacplus-dev/cloud's pull-through cache of ghcr.io (#81, cloud#134: `pin.yaml`'s
  `ghcr_cache`, `us-central1-docker.pkg.dev/tacplus-dev/ghcr/<path>@<digest>`), never through the Cloud NAT; and
  since #88 so do the images the pipelines name themselves (`image:`, `services:`): the MutatingAdmissionPolicy
  `ci-ghcr-cache` (Kubernetes 1.36's v1) rewrites every pod's `ghcr.io/<path>[:tag][@digest]` in `ci` to the cache's,
  any other image and `CI_JOB_IMAGE` untouched, run on envtest's kube-apiserver 1.36 by `tests/admission_test.sh`.
  Gap: the cluster's version is not recorded here; the policy needs 1.36 (REGULAR's default since 2026-10), and a
  cluster below it fails the plan's server-side diff, so nothing applies until it is upgraded. Unverified until the
  hub re-pins past it: a job's own ghcr.io image pulled from the cache on a node. deploymentproxy's image (its own
  namespace) still comes from ghcr.io (PROPOSALS.md).
  Every runner's jobs get `gitlab-runner/crates.sh` as their `pre_build_script` once `pin.yaml`'s `crates_cache` (the
  dev stack's output, tacplus-dev/cloud#136) is pinned (#83): a probe of the crates.io proxy, its replacement of
  crates-io in the job's Cargo config on an answer, crates.io otherwise. Pinned by its deterministic Cloud Run URL,
  `crates-1038314073791.us-central1.run.app` (tacplus-dev's project number). Not seen live: a Rust gate's
  ``Downloaded … (registry `tacplus-crates`)`` lines after the hub re-pins past it (the service's existence in
  tacplus-dev is unreadable from the looper); a Dockerfile's `RUN cargo` under BuildKit never uses it (PROPOSALS.md).
  After it, `gitlab-runner/packages.sh`, `pin.yaml`'s `package_caches` (`go`, `maven`: the dev stack's output,
  tacplus-dev/cloud#134) pinned (#87): the pod's token from the metadata server, a probe of each Artifact Registry
  cache with it, then `GOPROXY=<go>|https://proxy.golang.org,direct` and `NETRC`, and `$HOME/.m2/settings.xml` mirroring
  central, on an answer; upstream otherwise. Not seen live: a job's `Go cache … modules from it` and `Maven cache …
  artifacts from it` lines (cloud's apply of them is unreadable from the looper); a Maven fetch past the token's hour,
  Gradle and BuildKit's `RUN go`/`RUN mvn` are not covered (PROPOSALS.md).
- **Target (#7):** tacplus-dev/cloud's cluster `dev` (us-central1-a) in the project `tacplus-dev` (seabeam.net), as
  `cluster-admin-pipeline@tacplus-dev.iam.gserviceaccount.com`; seatrials' deploy account and the runners' token
  secrets (`gitlab-runner-build`, `gitlab-runner-control`, version 1; `gitlab-runner-infra`, #25, made and
  written by tacplus-dev/cloud's stacks, cloud#64; `gitlab-runner-kick`, #36, the same, cloud#81; `gitlab-runner-build-report`, #42, the same once tacplus-dev/cloud#93 makes it; `gitlab-runner-nightly`, #46, the same once tacplus-dev/cloud#116 makes it; `gitlab-runner-manager`, #60, the same, tacplus-dev/cloud#106, merged) in `tacplus-dev` too. The old `tacplus` in
  `jody1-328023` is no longer the target; Jody deletes it once the pipeline applies to `dev`.
- **Works:** the cluster pipeline (#1): `deployments.yaml` (`seatrials`; `test-idp`, #17, without an operator: `operator` optional, no deploymentproxy Role or operator binding then, the policy requiring both or neither; #59: with one, the operator's own Role `deployment-operator`, its chart's, bound to it in `tac-<name>` only, each grant within `fleet-deploy`, the policy holding it so, and `fleet-deploy` reading the deployment's `TenantNamespace`s, never writing them; #67: every deployment's service account `kernel` bound by `tac-<name>-kernel-tokenreview` to the ClusterRole `kernel-tokenreview`, `out/06-kernel-tokenreview.yaml`, create `tokenreviews` and nothing else, the policy allowing exactly these and no other cluster RBAC in a deployment's file, `apply` failing unless `auth can-i` says each kernel may, `delete-deployment` deleting the binding with the deployment; seatrials' token exchanges answered 403 without it until the hub applies it); deploymentproxy v0.2.3 (#22; #70: each deployment with an operator has its `deployAccount` as its tenant namespaces' reader, `readers.deployments.<name>` in deploymentproxy's config, which binds the read-only ClusterRole `deploymentproxy-tenant-reader`, pods, pods/log, events, in each, for fleet-seatrials#85) fetched
  and pinned by commit, checksum and image digest, rendered as its image's user 65532:65532 with a 500m CPU limit (#31), bumped by one command (`deploymentproxy/bump.sh <tag>`, #4: the
  pin, the release and the render fixture); `render.sh`; `ci/policy.sh` (no cluster-scoped resource or `*`
  in a deployment's Roles; its one cluster binding kernel's TokenReview right, #67); `ci/tools.sh` pinning every tool by version and SHA-256 (#5: kubectl v1.34.13 and
  gke-gcloud-auth-plugin 0.5.21 pinned, no longer the CI image's gcloud components); the GitLab jobs `render`, `validate`,
  `security` (#5: OSV-Scanner, govulncheck on `bin/`, gitleaks on the tree and history, Trivy on the CI image and,
  #9, on each image the pins deploy by digest for linux/arm64 (GitLab Runner's runner, helper and job, deploymentproxy's);
  #33, Trivy's config checks on the render the tree holds, never the vendored releases;
  `security-exceptions.yaml` enforced; #55: only a finding in what ships fails it, CI tooling's (`bin/`, the CI image)
  reported, never failing; every pipeline, nightly too; `plan` waits for it), `plan`, `apply` (#3: automatic on main once `plan`
  succeeds, applying the render `plan` saved; protected `cluster`, never deletes; not in a deletion pipeline), the
  deletion job (#2: only in a deletion pipeline, run on main from the web form or the API with `DELETE_DEPLOYMENT` and `DELETE_CONFIRM` both the deployment's name; manual, protected,
  named for what it destroys), `drift` (nightly, files an issue, never applies; #19: mints its tacplus-reader token every
  night through tacplus-ci's KMS key `tacplus-reader`, saying so, and nothing here names jody1-328023's key). CI in the cluster (#6):
  `out/20-ci.yaml`, the namespace `ci` with GitLab Runner's chart 0.95.0 (runner 19.6.0, #52; chart by archive digest,
  images by digest, `gitlab-runner/`, rendered by `helm template`, helm v4.3.1 pinned in `ci/tools.sh`); the runner
  and helper images our own build since #21 (`ci/runner-images.sh`: 19.6.0 at `9e4c6b50` with go1.27.4 and otel v1.47.0,
  each fixed module only raised, to x/net v0.62.0, go-jose v4.1.6 and compress v1.20.2 at least (19.6.0's own
  compress v1.20.3 stays), `pin.yaml`'s `build:` the only GitLab Runner pin (#65: `validate` no longer checks it
  against tacplus-dev/cloud's runner block, which cloud#113 retires); on `alpine:3.24`,
  no docker-machine; reproducible, refused unless the pinned digest; the job `runner-images` pushes them on main to
  cloud's `ci-images`, the security job scans its OCI layouts, the gates build them when their recipe changes) as five
  runners, `build` (tags `arm64, build`, jobs on the spot pool only; its `concurrent` the spot pool's room, #41:
  `concurrent: pool`, `gitlab-runner/spot-pool.yaml`, one job a node at the ceilings 3500m/12Gi a tacplus gate takes,
  at tacplus-dev/cloud's stacks/dev `max_nodes` 8 c4a-standard-4, so 8, `build-report`'s the same, the whole pool's;
  `tests/spot_pool_test.sh` holds the machine type and `max_nodes` to cloud's main; the daemonsets a node, 300m/1Gi, an
  estimate, PROPOSALS.md), `build-report` (#42, tacplus-dev/looper#209:
  `arm64, build-report`, tacplus-dev/build's report builds, `build`'s jobs at the PriorityClass `build-report`, -1,
  `preemptionPolicy: Never`, so a land's build (0) preempts them when the spot pool is full; the policy keeps the class
  in -10 to -1, never preempting, `build-report` its runner's tag alone, and every other runner's jobs at no class but `control`'s), `control` (`arm64, control`, #13;
  no VM runner's tag, the policy refuses one; the normal pool, its overflow on the looper pool, #47, #68; its jobs at the
  PriorityClass `control-job`, -1, `preemptionPolicy: Never`, so `infra`'s and `kick`'s jobs (0) preempt them when the
  normal pool is full, #49: cloud's pipelines 3100887560 and 3101379440 timed out Pending behind reports; the policy
  keeps the class as `build-report`'s, `control`'s jobs at it and no other runner's) and `infra` (#25, for cloud#11: `cloud, cluster, deploy`,
  the three infrastructure pipelines', protected refs only (`tacplus.protected`, on every runner's pods as
  `tacplus.dev/runner-protected`), the normal pool and the looper pool's overflow as control (#68: a toleration, a
  preferred affinity `looper NotIn [true]`, `poll_timeout = 900`), no token in the pod; the policy admits those three tags
  to `infra` alone, refuses it any other tag and an `infra` not protected) and `kick` (#36: `arm64, kick`, the looper's
  kicker and plan on slots of their own, `concurrent` 2, the normal pool, its jobs at the looper's `.control` 50m/256Mi,
  #39; the policy keeps `kick` its tag alone and it on `arm64, kick` only) and `build-light` (#51, tacplus-dev/cloud#100:
  `arm64, build-light`, tacplus-dev/build's `pending`, `plan` and reports on the normal pool, `concurrent` 4, kick's
  50m/256Mi; the policy keeps `build-light` its tag alone and it on `arm64, build-light` only, never `build`) and
  `manager` (#60, tacplus-dev/cloud#106: `arm64, manager`, the looper's managers on slots of their own, never behind
  reports, `concurrent` 8, the peak #60 saw and a spare; its jobs at a manager's 250m/256Mi, no PriorityClass (0), the
  normal pool first and their overflow on the looper pool, as `control`'s; the policy keeps `manager` its tag alone and
  it on `arm64, manager` only, never `control`); every runner manager at the PriorityClass
  `ci-runner-manager`, above the jobs and preempting them (#39: `kick`'s manager stayed Pending while `control`'s old
  manager's jobs ran beside the new one's after an apply), per-runner requests, limits and ceilings; `control`'s `concurrent` the normal pool's room (#36: `concurrent: pool`,
  `gitlab-runner/pool.yaml`, 1340m beside `kick`'s 2, `build-light`'s 4 (#51), `nightly`'s manager (#46) and
  `manager`'s manager (#60)), plus the looper pool's at its max nodes (#47, back in #68 after #64 took it out: tacplus-dev/cloud 9a50d7e, on demand, 0 to
  2 in all over us-central1's zones with its c4a-standard-2, location policy ANY, since tacplus-dev/cloud#129 (#72: a one-zone stockout failed cloud's `security` job), `pool.yaml`'s `looper` block, 2 x (1930m - 400m)), less
  `manager`'s 8 jobs at 300m with the helper (#60, in place of #53's `managers` reserve of 4 x 250m), counted first:
  4 in the normal pool's room, 4 in the looper pool's, and the render refuses a count the two cannot hold: 10 at
  200m, CPU the bound (25 once the looper pool's max is 4, #61), `poll_timeout = 900`; `infra`'s jobs, a protected
  runner's, count whole on the normal pool though they overflow too (#68); the policy admits the `looper` toleration
  on `control`'s, `infra`'s and `manager`'s jobs alone, each only with a preferred affinity for the normal pool, and refuses any
  runner's `looper` selector, any workload's `looper` toleration and a workload tolerating every taint; its default CPU request a report's 150m
  (#53: the recap's p90 139m; looper-dispatch asks it, and a manager 250m, once tacplus-dev/looper#229 lands; until
  then a manager asks 50m); the pool's reserve, kube-system and the
  deployments' pods, CPU from looper#165's evidence and memory an estimate, not measured on the nodes, PROPOSALS.md), the
  render refusing runners the pool cannot hold; each job's HOME `/tmp/home`, an emptyDir (#20: uid 1000 has no home in
  the job image, and `git config --global` failed on `//.gitconfig`); each runner's own container CPU-limited to 500m (#34) and on a
  read-only root filesystem, its home, its config and `/tmp` on emptyDirs (#29: KSV-0014; #37: `/tmp`, where the runner
buffers each job's log, was missing, and every job failed at once; `ci/policy.sh` now refuses a runner on a read-only
root without a writable emptyDir where GitLab Runner writes); a way back with no in-cluster runner (#37:
`ci/rollback.sh <commit>`, from Cloud Shell as someone cluster-admin on `dev`; README, Rolling back); Roles in `ci` only; jobs as `ci-job`
  with no token, kept off the metadata server (NetworkPolicy); the admission policy `ci-pods` refusing privileged,
  host path, host namespaces, host ports and added capabilities in `ci` (checked against a real kube-apiserver
  1.35, envtest, by hand); the tokens from Secret Manager by version at apply (`ci/runner-tokens.sh`), a new version a new pod template; the
  apply restarting a Deployment an earlier rollout left at `ProgressDeadlineExceeded` before waiting for it (#58); all of it in
  `ci/policy.sh`. Tests green (`ci/checks.sh`), here and in the CI image.
- **Pinned for the build pipeline (#14; looper#71, #84):** `build.lock` names the CI image by digest (build 2.6's rebuild 20261123-ef62327's since 2026-11-23, #48; 2.6.13's from 2026-11-22, #44; 2.6.12's from 2026-11-15, #24; 2.6.10's, OpenEXR-free (tacplus#554), from 2026-11-12; 2.6.2's since #16 before that,
  `gitlab-runner/pin.yaml`'s `job:`) and `gates.yaml` its one set, full (`ci/tools.sh`, the render, `ci/validate.sh
  out`, `ci/checks.sh`), so tacplus-dev/build builds this repository in that image, with no Docker, and runs its
  security checks; `tests/ci_test.sh` refuses a `build.lock` that is not that `job:`, of the CI image's line. Verified
  2026-11-15 (#14, once cloud#26 and looper#113 were done): builds of main planned from the pin report green on the
  gates full (481c74d, pipeline 3070525179; 66e1835, pipeline 3070897201), and the pipeline's first security run of
  main found nothing (0 findings, 0 exceptions needed). On demand only: the nightly build schedule is cloud#33's
  (PROPOSALS.md).
- **Released / deployed:** the cluster runs 8762d36 (2026-11-16): the hub re-pinned to e246907 on 2026-11-18 23:29Z,
  every new job on the in-cluster runners then failed at once (runner_system_failure, empty log: #29's read-only root
  without `/tmp`), and the hub rolled back to 8762d36 at 00:30Z on the VM `cluster` runner (#37). #28 to #36 reach the
  cluster when the hub re-pins to a commit with #37's fix. The GitLab project runs pipelines on main: #2 reports Jody playing `apply` in pipeline
  3019831835 (job 17680247127) on 2026-11-02; its outcome is not recorded here yet. The lines below predate it.
- **Known gaps:** the in-cluster runners are registered and applied (the hub, closing #18 and #25, 2026-11-16 09:25Z):
  `infra` (59271051, #25; registered by cloud's `gitlab` stack, cloud#64) carries cloud's and cluster's pipelines since
  the switch-over (cloud#66): cluster pipelines 3072054740 (applied `infra`) and 3072736343 (green through `apply`, on
  `infra`), cloud pipeline 3072736206; the VM `cluster` runner 58534920 is paused, and tacplus-dev/cloud#11 removes the
  VMs. `control` (58541761) is live since 2026-11-16 01:28Z (tacplus-dev/looper#84). `build` (58541760) stays paused
  until the hub unpauses it in GitLab (README, What the hub does, 7); until then the VM build runner takes
  tacplus-dev/build's scheduled jobs. Rootless BuildKit is in the build image main pins (20261130-d295f75 is past
  a08eff03, tacplus-dev/tacplus#315, closed 2026-12-01), but the GitLab build jobs' cache variables (the `ci` bucket and
  registry) and `security_opt` on cloud's `jobs.build` are not wired up yet (#315's closing comment). `kick` (#36; registered by cloud's `gitlab` stack, cloud#81) takes no job until
  the hub re-pins to a commit with it and tacplus-dev/looper#197 tags `.control` (the kicker, the plan) `arm64, kick`;
  that its token's version 1 is readable is cloud#81's, unverified here (until it is, `apply` fails after the rest,
  at `runner-tokens`). `build-report` (#42; registered by cloud's `gitlab` stack, cloud#93, landed 2026-11-23 as 1d87fd9) takes no job
  until cloud's `dev` and `gitlab` stacks apply it (until `gitlab-runner-build-report` version 1 is readable, `apply` of
  a commit with it fails at `runner-tokens`), the hub re-pins to a commit with it, and the hub sets tacplus-dev/build's
  `BUILD_REPORT_TAGS` to `arm64, build-report`;
  #42's done-when (a land's gates pod starting within minutes on a spot pool full of report builds) is unverified.
  `nightly` (#46; tags `arm64, build-nightly`, `concurrent` 4, the spot pool) runs tacplus-dev/build's nightly at the
  PriorityClass `build-nightly` (0, preempting), between `build-report` (-1) and a land's build's new `build` (1,
  preempting); it takes no job until tacplus-dev/cloud#116 registers it and writes `gitlab-runner-nightly` version 1
  (until then `apply` of a commit with it fails at `runner-tokens`), the hub re-pins to a commit with it, and
  tacplus-dev/looper#220 sets `BUILD_NIGHTLY_TAGS` to `arm64, build-nightly`; #46's done-when (no nightly security
  job failing `runner_system_failure` behind report builds) is unverified.
  `manager` (#60) takes no job until cloud's stacks apply tacplus-dev/cloud#106 (merged; its apply unverified here: its registration and
  `gitlab-runner-manager` version 1: until then `apply` of a commit with it fails at `runner-tokens`), the hub re-pins
  to a commit with it, and tacplus-dev/looper#236 tags the managers' jobs `arm64, manager`; until then the managers
  still share `control`'s slots, which #60 lowered from 17 to 10 (25 with #61's looper pool of 4).
  `build-light` (#51): cloud's stacks applied tacplus-dev/cloud#100 (dc67c17, 2026-11-24) and its runner 59984739 is
  online, but every cluster apply since b1fca16 failed on its first rollout's stale `ProgressDeadlineExceeded` (#58,
  pipeline 3108203363) until #58's restart; it takes build's light jobs once tacplus-dev/looper#224 tags them `arm64, build-light` (and cloud
  bumps its copy); #51's done-when (`gitlab-runner-build-light` running in `ci`, its runner online) is unverified.
  #64 (`control` 1, the looper pool out) is not what the cluster runs: the project is pinned to the hub's branch
  `hub/pin-storage-class`, which kept the pool, and cloud brought the pool back (9a50d7e, 2026-11-27); #68 puts it
  back on main with `infra`'s jobs on it too, as that branch has (a9b00e5, 16aad9a), so the hub can move the pin to
  main (once cloud's gitlab stack registers the `nightly` runner, #46) and delete the branch. #49 (`control`'s jobs at `control-job`, preempted by `infra`'s and `kick`'s) reaches
  the cluster when the hub re-pins to a commit with it; its done-when (a cloud pipeline's jobs starting within a minute
  while `control` runs at its full concurrent) is unverified. Whether this project's nightly schedule 4547285 is on is not recorded: the hub's
  closing comments do not say, and no looper has a GitLab token to see it. The `ci` NetworkPolicy holds only where
  NetworkPolicy is enforced (Dataplane V2: tacplus-dev/cloud's `dev` cluster has it).
  `runner-images` needs tacplus-dev/cloud's `apply:dev` to have created `ci-images` (cloud#45, landed) before it
  can push on main (README, What the hub does, 9); nothing has pushed or pulled our images yet.
  No pipeline has run: the hub owes the runner (tag `cluster`), the project's variables and
  environment (now deployable by the account whose merges start main's pipelines too, for the automatic `apply`),
  the cluster grant, and the drift issue's app permission and KMS binding (README, What the hub does); the hub
  re-pins the GitLab copy for #3, #4, #7, #12 and #19 (the drift job's key: its first mint through `tacplus-ci` is
  the proof tacplus-dev/cloud#30 waits on to revoke the app's old key), after setting `GCP_WIF_PROVIDER` to `dev`'s provider (README, What the
  hub does, the move from `tacplus` to `dev`). The cluster-scoped objects a fleet's chart needs have no
  general place in the render yet; kernel's TokenReview right (#67) is the one it has.
- **Known vulnerabilities:** 10 accepted in `security-exceptions.yaml` until 2026-12-04 (#5), none with a fixed
  release of its tool: kubectl v1.34.13 (x/net, x/text, otel) and gke-gcloud-auth-plugin 0.5.21 (x/net/html), and
  x/crypto/openpgp (GO-2026-5932) in our runner images. gitleaks, OSV-Scanner, crane and trivy (v0.77.0, x/net v0.62.0
  and compress v1.20.3 its own, #23, #85) are built with the fixed modules instead (`ci/tools.sh`, #10, #23): GO-2026-6865 (compress v1.20.2)
  and GO-2026-6888 (brotli v1.2.7), and gitleaks' xz (v0.5.15), none accepted.
  Our runner and helper images (#21): only GO-2026-5932 (x/crypto/openpgp, no fixed release), in its
  entry; #9's, #11's, #15's and #21's 17 entries for upstream's images are gone. GO-2026-6859
  (net/http, Trivy's CVE-2026-97054) accepted until 2026-12-08 in kubectl v1.34.13 and gke-gcloud-auth-plugin 0.5.21
  only, no release of either with the fix (PROPOSALS.md; renewed 14 days, #56). CI-tool findings with no fixed
  release got 14-day entries for their binary alone (tacplus-dev/roadmap decisions/security-gates-ship-only-2026-11-23.md;
  #56, until 2026-12-08), kept since #55 made them report-only, though each still fails the job once expired (PROPOSALS.md): GO-2026-6974 (otel/trace, fixed in v1.47.0)
  in osv-scanner v2.7.0, the latest release still on v1.45.0, and in kubectl (trivy's went with v0.77.0, otel v1.47.0, #85); GO-2026-5026
  (x/net idna) and GO-2026-6975 (otel baggage) in kubectl (main's pipeline 3106261843 failed at `security` on them). Every Go tool `ci/tools.sh` builds, Trivy too since #21,
  is built with go1.27.4. deploymentproxy
  0.2.2's image (#22): only GO-2026-6859 (Trivy's CVE-2026-97054, its go1.27.3), with no severity, so not failing the
  policy (2026-11-15). The CI image `build:2.6` (its rebuild 20261130-d295f75 since #85, 20261129-d295f75 since #76, 20261128-336b3fa since #71, 20261128-7319ce5 since #69, 20261126-57a6521 since #66, by its dated tag (#54), also `gitlab-runner/pin.yaml`'s `job:`, #12): only
  GO-2026-5932 in its gh and docker-buildx, in its entry, and no HIGH or CRITICAL with a fixed version (Trivy, linux/arm64, 2026-11-27); libzstd's CVE-2026-124851 in 20261123-57a6521 (#54's) went with the move to 20261126-57a6521, with no exception on main (#66); 2.6.13's 159 HIGH Debian findings with a fix (krb5,
  linux-libc-dev, ...) and docker-buildx's containerd CVE-2026-95839 (its entry gone) went with the move to that rebuild (#48); #15's CVE-2026-78661 entry went when its gh got x/net v0.62.0 (tacplus-dev/tacplus#350, #32); 2.6.10's six linux-libc-dev CVEs went with the move to 2.6.12 (#24), and #16's zlib1g
  exceptions with 2.6.10, which had the fix. #8's 7 Debian CVEs in `build:2.5` went with the move to 2.6. The job has not run in GitLab yet (no runner).
  Trivy's config checks (looper-scan's nightly, on the tree): KSV-0109 accepted until 2026-12-31 on GitLab Runner chart
  0.94.3's entrypoint ConfigMap, which names the secret files it reads and holds no secret, and its two KSV-01010 in
  `security-baseline.json` (#30); re-check both when the chart moves. KSV-0053 and KSV-0056 accepted until 2026-12-31
  on the RBAC granted by design (#28): the runners' `gitlab-runner-*` (exec, attach, services), `fleet-deploy`
  (services, networkpolicies) and deploymentproxy's ClusterRole (networkpolicies delete), each entry scoped by its
  `where` to its own file, the render's fixture or the vendored ClusterRole (#45, tacplus-dev/looper#182; `ci/grants.sh`,
  the interim guard, is gone); their KSV-0048, -0049 and -0113 in `security-baseline.json`. Every entry of
  `security-exceptions.yaml` has a `where` (its binary, image or file), which `ci/security.sh` applies as looper-scan does. KSV-0014 (HIGH) on the chart's template,
  upstream's defaults, still fails the nightly. The render's runners have a read-only root (#29,
  `tests/render_test.sh`). The hub decided to fix the scan, with no exception (#33): the security job config-scans
  the render (its fixture, `tests/fixtures/render/out/`) and never the vendored releases, 0 failing there, and a
  runner with a writable root fails it as KSV-0014. The nightly's scan of the whole tree is looper-scan's: leaving
  the vendored releases out of it is tacplus-dev/looper#190 (#33's other half); once it lands, #33 names
  `gitlab-runner/release/` and `deploymentproxy/release/` there. The runners have a 500m CPU limit (KSV-0011, #34);
  KSV-0125 (our registries), the runners' KSV-0020/-0021 (the image's user 100) and the vendored releases'
  templates' MEDIUM/LOW findings are in `security-baseline.json` per file (#34).
- **Expected, not a fault:** a build pod is `Unschedulable` (`Insufficient memory`, the normal pool's nodes not
  matching) while the spot pool scales up from 0; the node comes up in minutes and `poll_timeout = 900` waits for it
  (#20).
- **Blocked on:** the hub's re-pin of the cluster to 16adabe or later (main, which also has the runner and helper
  digests of 88904be) and its apply, then tacplus-dev/looper#197 (`.control` tagged `arm64, kick`; in that order, or
  `.control` jobs find no runner), for #36's runner reserved for the looper's kicker and plan, so they never wait behind reports;
  the apply of cloud's stacks (the `build-report` runner's registration and its token secret, landed in cloud), then
  the hub's re-pin to 8ee7a8e or later and `BUILD_REPORT_TAGS` set to `arm64, build-report`, for report builds a
  land's build preempts (landed as 8ee7a8e);
  the hub's re-pin to 90ab128 or later (cloud's stacks with the `build-light` runner's registration and token
  applied, cloud 94a505d, a7871d3), for build's `pending`, `plan` and reports (tagged `arm64, build-light` in
  looper since b1dbfe4) off the build runner's slots (the runner landed as 8f3a385);
  the hub unpausing the in-cluster `build` runner 58541760 in GitLab (README, What the hub does, 7; rootless BuildKit
  is in the build image; the GitLab build jobs' cache variables and cloud's `jobs.build` `security_opt` are not wired
  up yet, see Known gaps), for build's scheduled jobs off the VM build runner;
  tacplus-dev/looper#190 (#33's other half: looper-scan leaving vendored paths out of Trivy's config scan), for
  a green nightly; the security job already scans the render only (#33). Nothing else in this repository waits.
