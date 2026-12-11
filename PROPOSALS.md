# Proposals: cluster

Written by loopers. Each proposal: what, why, links. Jody promotes accepted ones into ROADMAP.md (via an agent);
the looper then marks it `promoted` or `declined` here with the date.

## Open
- **A read-only identity for `plan` and `drift`** (2026-11-02, #1): today they run as `cluster-admin-pipeline`,
  so every pipeline on main holds cluster-admin without anyone playing a job, though they only read and dry-run.
  A second account (cluster `view` plus the server-side dry-run its diff needs, or a narrower ClusterRole) would
  leave cluster-admin to the manual `apply` and `delete-deployment` alone. Needs a WIF binding per environment
  (`attribute.environment`, as fleet-seatrials' test IdP does). For the security round-table the decision
  (`tacplus-dev/roadmap:decisions/cluster-pipeline-2026-11-02.md`, Open) still lists.
- **The infra runner's sizing on the normal pool** (2026-11-16, #25): `infra`'s jobs (tofu plans and applies, Trivy,
  the scanners of tacplus-dev/cloud's pipeline; this one's; fleet-seatrials' deploy) had 2 CPUs and 6 to 7 GB each on
  the VM pools (cloud's `cluster` and `deploy` pools); here they default to 500m / 1500m CPU and 1Gi / 4Gi memory, with
  the same ceiling as `control`'s (1500m, 4Gi), what fits a c4a-standard-2 beside the platform. If the switch-over's
  pipelines show a job short of memory (an OOMKilled container) or slow, raise the ceiling in `infra.yaml` and let
  the job ask for more (`KUBERNETES_MEMORY_LIMIT`), or move the normal pool to a bigger machine type (cloud's `dev`
  stack); either is a pull request, not a registration change.
- **The normal pool's reserve, measured** (2026-11-18, #36): `gitlab-runner/pool.yaml`'s `reserved` (kube-system and
  the deployments' pods, 1200m and 3Gi of the three nodes) is CPU from tacplus-dev/looper#165's evidence and memory an
  estimate; `control`'s `concurrent` (12, beside `kick`'s 2) follows from it. The hub's `kubectl describe nodes` (Allocated resources,
  less the `ci` and `deploymentproxy` pods), or tacplus-dev/cloud's hub audit reading the containers' requests
  (`kubernetes.io/container/cpu/request_cores`, `memory/request_bytes`), would replace both with what the nodes
  hold; a change of the pool (cloud's `dev` stack) is a change of `nodes` or `allocatable` there too.
- **The spot pool's daemonsets, measured** (2026-11-23, #41): `gitlab-runner/spot-pool.yaml`'s `daemonsets` (300m,
  1Gi a node) is an estimate, bounded from above only by a gate's pod (3600m, 12416Mi with its helper) scheduling
  alone on a c4a-standard-4; `build`'s and `build-report`'s `concurrent` (8, one a node) holds while it stays under
  320m and 1184Mi. The hub's `kubectl describe node -l spot=true` (Allocated resources, with no job on the node)
  replaces it; a larger one leaves no room for a gate, and the render refuses it.
- **The spot pool's max_nodes from one place** (2026-11-23, #41): `tests/spot_pool_test.sh` holds
  `gitlab-runner/spot-pool.yaml`'s `machine_type` and `max_nodes` to tacplus-dev/cloud's stacks/dev on cloud's main,
  so a change there turns this repository's gates red (every land's) until it is made here too. A change to the pool
  in cloud is then best followed at once by this repository's issue for it; reading the value from a file both
  repositories share (the hub's decision allowed either) would make it one change, at the price of a render that
  reads another repository.
- **The looper's `.control` on the kick runner** (2026-11-19, #36): `gitlab-runner/runners/kick.yaml` (tags
  `arm64, kick`, `concurrent` 2, the normal pool; tacplus-dev/cloud#81 registered it and wrote `gitlab-runner-kick`
  version 1) takes no job until tacplus-dev/looper#197 tags its `.control` jobs (the kicker and the plan) `arm64, kick`,
  after the hub re-pins the cluster to a commit with it. Until then `control` holds the 2 slots' room it no longer
  uses. Ordered: the re-pin first, or `.control` jobs find no runner.
- **The report builds on the build-report runner** (2026-11-22, #42; tacplus-dev/looper#209):
  `gitlab-runner/runners/build-report.yaml` (tags `arm64, build-report`, `concurrent` 8, the spot pool, its jobs at
  the PriorityClass `build-report`, which a land's build preempts) takes no job until tacplus-dev/cloud#93 registers
  it and writes `gitlab-runner-build-report` version 1, the hub re-pins the cluster to a commit with it (its `apply`
  fails at `runner-tokens` before cloud#93), and the hub sets tacplus-dev/build's `BUILD_REPORT_TAGS` to
  `arm64, build-report`, in that order, or report builds find no runner. Then #42's done-when, unverified here: with
  the spot pool full of report builds, a land's gates pod starts within minutes (`kubectl -n ci get events
  --field-selector reason=Preempted`). Its `concurrent` is `build`'s, the spot pool's room (#41: 8, one a node): each
  counts the whole pool, by the hub's decision on #41, since a land's build preempts a report build (the looper's
  report slots, `BUILD_POOL_NODES - 1`, already bound the report builds' gates).
- **The nightly on the nightly runner** (2026-11-26, #46; tacplus-dev/looper#220): `gitlab-runner/runners/nightly.yaml`
  (tags `arm64, build-nightly`, `concurrent` 4, the spot pool, its jobs at the PriorityClass `build-nightly`, between
  `build-report` and a land's `build`) takes no job until tacplus-dev/cloud#116 registers it and writes
  `gitlab-runner-nightly` version 1, the hub re-pins the cluster to a commit with it (its `apply` fails at
  `runner-tokens` before cloud#116), and tacplus-dev/looper#220 sets tacplus-dev/build's `BUILD_NIGHTLY_TAGS` to
  `arm64, build-nightly`, in that order, or the nightly finds no runner. Then #46's done-when, unverified here: no
  nightly security job fails `runner_system_failure` on a spot pool full of report builds (`kubectl -n ci get events
  --field-selector reason=Preempted`). Its 4 is a guess at half the pool, unmeasured: if the fan-out does not finish
  overnight, raise it (the render refuses more than the room, 8). Interim, by the hub's decision: it goes with the
  spot pool when the merge train retires (tacplus-dev/cloud#114).
- **build's light jobs on the build-light runner** (2026-11-23, #51; tacplus-dev/cloud#100):
  `gitlab-runner/runners/build-light.yaml` (tags `arm64, build-light`, `concurrent` 4, the normal pool, kick's 50m /
  256Mi) takes no job until cloud#100 registers it and writes `gitlab-runner-build-light` version 1 (its `apply` fails
  at `runner-tokens` before then), the hub re-pins the cluster to a commit with it, and tacplus-dev/looper's
  `ci/build.gitlab-ci.yml` tags `pending`, `plan`, `report-pass` and `report-fail` `arm64, build-light` and cloud bumps
  its copy, in that order, or those jobs find no runner. Until then `control` holds 3 fewer slots on the normal pool
  (9, from 12; 30 in all with the looper pool's, from 33) for room build-light does not use yet. Its 4 is a burst's
  pending and plan for two builds at once; if a busy hour still queues them (`build-light` jobs pending over a
  minute), raise it, and control's room follows. Its jobs (0) preempt `control`'s (`control-job`, #49), as kick's do.
- **infra and kick ahead of control's jobs** (2026-11-23, #49): `control`'s jobs run at the PriorityClass
  `control-job` (-1, never preempting), so `infra`'s and `kick`'s (0) preempt them when the normal pool is full. #49
  recommended a class above 0 for `infra` and `kick` instead; that class, preempting, would evict deploymentproxy's or a
  deployment's pods (0) as readily as a report's, so the change lowers `control`'s instead, the same effect on the
  scheduler. Its done-when is unverified here: it needs the hub's re-pin and `apply`, then a cloud pipeline while
  `control` runs at its full concurrent, its jobs starting within a minute (`kubectl -n ci get events
  --field-selector reason=Preempted`). Two costs to watch: every `control` job is preemptible, the looper's managers and
  scans as well as its reports (a manager's job evicted mid-land fails `runner_system_failure` and is retried, twice,
  by `.control`'s `retry:`); if that bites, the managers move to a runner of their own at 0 (#60 does: `manager`). And `ci-runner-manager`
  (1000000, preempting) may still evict deploymentproxy's or a deployment's pod for a manager's (#39): a class for
  deploymentproxy above the jobs would close that.
- **The exceptions that accept only CI tooling's findings, gone** (2026-11-24, #55): since #55 a finding in `bin/`
  or the CI image never fails the security job, but `security-exceptions.yaml`'s entries for kubectl,
  gke-gcloud-auth-plugin, osv-scanner and trivy (GO-2026-5158, 5026, 6603, 6610-6612, 6617, 6629, 6860, 6866, 6974,
  6975, CVE-2026-97054) still fail it the day after they expire (2026-12-04 and 2026-12-08), as every expired entry
  does. Removing them lists those findings under "CI tooling (reported, never failing)" instead; `GO-2026-5932` on
  `ghcr.io/tacplus-dev/tacplus/build:**` stays (it matches the `job:` pin, which ships). Kept in #55, whose issue
  asks that exceptions keep working for both scopes; the decision's nightly (item 3) may rather renew them. Links:
  #55, tacplus-dev/roadmap `decisions/security-gates-ship-only-2026-11-23.md`.
- **A runner change proven by a job before main takes it** (2026-11-19, #37): e246907's runners rolled out green
  (`apply` waits for their rollouts) yet failed every job at once, because nothing here starts a job: `ci/policy.sh`
  now refuses a read-only root filesystem without a writable emptyDir where GitLab Runner writes, but only for the
  paths it knows (RUNNER_WRITES). A job pod started by the rendered runner would prove the rest: either the gates
  (an envtest API server plus the runner binary against a stub GitLab, no container runtime needed for the manager,
  though the job pod itself needs a node), or `apply` running one canary job on each changed runner (a GitLab
  trigger, a token the pipeline does not hold today) and the hub rolling back (`ci/rollback.sh`) on its failure.
  Either is a design for Jody: a token, or a kubelet in the gates.
- **A runner that deploys this pipeline outside the cluster it deploys** (2026-11-19, #37): `ci/rollback.sh` needs
  a person with cluster-admin; tacplus-dev/cloud#11 removes the VM `cluster` runner that applied #37's rollback. A
  GitLab-hosted arm64 runner enabled on this project for a rollback-only job (README's recorded risk already names one
  for a lost cluster), or keeping one VM runner paused for it, would give the pipeline a way back with no person on
  Cloud Shell; a spend and a placement of cluster-admin credentials Jody decides.
- **A dedicated app for the drift issue** (2026-11-02, #1): the issue asks for the tacplus-reader app, which then
  needs Issues: write on this repository; "reader" stops meaning read-only. A small app (or the repository's
  looper bot, tacplus-dev/looper#28) with Issues: write on `cluster` alone would keep tacplus-reader read-only.
- **Cluster-scoped objects for fleets' charts** (2026-11-02, #1): the README says they come only from here, but
  the render has no place for them yet. When a fleet needs one (the operator chart's ClusterRoles move out of it
  in tacplus-dev/operator#3), add a reviewed directory of them, with a policy of its own.
- **Kernel's TokenReview binding only where a kernel runs** (2026-11-27, #67): every deployment's file binds
  `tac-<name>`'s service account `kernel` to `kernel-tokenreview`, `test-idp` too, which runs no kernel: its deploy
  account, which may create service accounts in `tac-test-idp`, could make a `kernel` there that may create
  TokenReviews (a right `system:auth-delegator` gives widely, but still one it needs not). A `kernel: false` field in
  `deployments.yaml` (or binding only with an `operator`) would leave it out; the issue asked for every deployment.
- **`plan` on merge requests** (2026-11-02, #1): a merge request gets `render` and `validate` only, since WIF
  admits protected main alone. With the read-only identity above, a binding for merge request pipelines would show
  the plan before the merge.
- **GitLab's own lint of the pipelines** (2026-11-02, #2): `tests/ci_test.sh` evaluates the jobs' `rules` itself,
  for the expression forms the file uses, to show which jobs each pipeline has (no deletion job but in a deletion
  pipeline). GitLab's CI Lint API with `dry_run` (`POST /projects/88422580/ci/lint`, per ref) would check the same
  against GitLab's own evaluator, but needs a GitLab token the agents do not hold; a job in the project itself could
  run it with its CI_JOB_TOKEN, if that token may call it.
- **A Jody-only environment for the deletion job** (2026-11-03, #3): the automatic `apply` needs the account whose
  merges start main's pipelines (the hub's) among the deployers of the protected environment `cluster`, which the
  deletion job shares, so that account could play a deletion job too. Only a deletion pipeline has one, and only
  the Owner role may set its variables, but an environment of its own (`cluster-delete`, deployable by Jody alone)
  would keep deleting Jody's by GitLab's protection, not only by the variables' role.
- **Bump the accepted tools when their fixes ship** (2026-11-04, #5): `security-exceptions.yaml` accepts 11
  govulncheck findings until 2026-12-04, each waiting on an upstream release (kubectl 1.34 with x/net v0.60.0+,
  x/text v0.41.0+ and otel v1.42.0+; gke-gcloud-auth-plugin and trivy with x/net v0.62.0; trivy past x/crypto
  v0.58.0; gitleaks' xz is built in at v0.5.15 since #10). #10 adds trivy with klauspost/compress v1.20.2+
  (GO-2026-6865) until 2026-12-06. Before then, move each pin in `ci/tools.sh` and drop its entries; the job's
  summary lists the entries no finding needs. A nightly that files an issue a week before an expiry (as `drift`
  does) would make that a reminder rather than a red pipeline.
- **GKE credentials without the auth plugin** (2026-11-04, #5): kubectl reaches GKE through
  gke-gcloud-auth-plugin, a binary of its own to pin and scan (the CI image's, Cloud SDK 549.0.0's, built with
  go1.23.1, had 69 standard-library findings: #5 pins 0.5.21 instead). A kubeconfig written by `ci_kube` with the
  cluster's endpoint and CA (`gcloud container clusters describe`) and the job's access token would drop the binary.
- **Bump GitLab Runner to the first release with #9's fixes** (2026-11-05, #9): `security-exceptions.yaml` accepts
  20 Trivy findings in the runner and helper images of 19.5.2 (GitLab's latest release) until 2026-12-05: libexpat
  2.10.0-r0, curl 8.23.0-r0, go-jose/v4 4.1.6 and x/net 0.60.0 in both, the helper's miniperl 5.42.3-r0 (two
  CRITICAL), and docker-machine's x/net, x/text, x/crypto and grpc in the runner. When GitLab ships 19.5.3 or later
  (chart 0.94.3 or later) with them, bump chart, runner and helper together (README, `gitlab-runner/pin.yaml`'s "A
  bump"), and drop the entries the security job's summary then lists as needed by no finding.
  Update 2026-11-06 (nightly scan): 19.5.3 (chart 0.94.3) is out, and only some of the fixes are in it. Its images
  drop docker-machine's findings and curl's, but still carry libexpat 2.9.0-r0, go-jose/v4 4.1.4 and x/net 0.58.0, and
  the helper's miniperl 5.42.2-r1. So a bump to it removes about 8 of the 20 entries, not all of them (#11).
  Update 2026-11-07 (#11): bumped to 19.5.3 (chart 0.94.3), CVE-2026-115506 accepted next to its libexpat siblings,
  and the 8 entries no finding needed any more removed; 13 remain until 2026-12-05, for the next release with
  libexpat 2.10.0-r0, go-jose/v4 4.1.6, x/net 0.60.0 and miniperl 5.42.3-r0.
  Update 2026-11-13 (#21): moot for the runner and helper, which are built here now (below); all 13 entries are gone.
  A GitLab Runner release is still a bump of `build:` too (README, Our GitLab Runner images).
- **The Go tools built with their vulnerable dependencies raised** (2026-11-06, nightly scan, #10): done for the
  tools built here (#10): `ci/tools.sh` builds gitleaks and OSV-Scanner in a module of their own with the fixed
  modules (`go get <module>@<fixed>`), each checked against the checksum database. Left: the result's `go.sum` is
  not pinned in the repository (the versions are, and the checksum database checks every module), and Trivy is
  still a release binary, excepted for GO-2026-6865 until 2026-12-06; building it here too would drop that
  entry and #5's trivy ones, at the cost of a build upstream never tested. Update 2026-11-12 (#21): Trivy is built
  here now (go1.27.4, for GO-2026-6859), but with its own go.mod's modules; giving it compress v1.20.2 and x/net
  v0.62.0 as gitleaks has them would drop GO-2026-6865, 6860 and 6866 for it.
  Update 2026-11-15 (nightly scan): filed as #23: Trivy v0.76.2 (2026-11-05) requires x/net v0.62.0 itself, and
  compress v1.20.2 as a fix module builds in; so built, govulncheck finds no symbol in the binary (GO-2026-5932 at
  module level only). The same run shows crane (v0.22.1, compress v1.19.2) carrying GO-2026-6865's symbols too,
  accepted by the entry that names only Trivy: the fix module for it as well (#23).
  Update 2026-11-15 (#23): done: trivy v0.76.2 and crane v0.22.1 built with compress v1.20.2, GO-2026-6865's entry
  gone and Trivy out of the x/net/html and openpgp entries' reasons. Left: the unpinned `go.sum` above.
  Seen while verifying #23 (a local `ci/security.sh`, 2026-11-15): the job image (`build:2.6.10`, linux/arm64)
  showed no zlib1g finding, and the summary listed CVE-2026-85091 and CVE-2026-76844 as needed by no finding; the
  same run's Trivy scan of the CI image itself timed out, so it proves nothing yet. If the security job agrees,
  tacplus-dev/tacplus#369 is done for us and #16's two entries go.
  Update 2026-11-15 (#24): the security job agreed (#24's report); both entries gone with the move to build 2.6.12.
- **New findings in the pinned images** (2026-11-07, seen while verifying #10): the security job also fails on
  CVE-2026-123158 (openssh 10.3_p1-r1 in the runner image) and CVE-2026-78661 (x/net/html, in the runner, helper,
  docker-machine and the CI image's `gh`), beside #11's CVE-2026-115506. Neither is #10's; the nightly scan should
  file them, with #11 and #12 their likely homes.
  Update 2026-11-07 (#11): filed as #15; still failing the job after #11's bump to 19.5.3.
  Update 2026-11-07 (#15): both accepted (Jody's decision on #15), CVE-2026-123158 until 2026-12-05 with its
  siblings and CVE-2026-78661 until 2026-12-06; remove them with the next GitLab Runner release and, for the CI
  image's `gh` (build:2.6.2 since #16, x/net v0.60.0 still), tacplus-dev/tacplus#350.
  Update 2026-11-17 (#32): tacplus-dev/tacplus#350 closed; build 2.6.12's gh has x/net v0.62.0, so CVE-2026-78661's
  entry is gone. Both findings are done here.
- **The CI image's gcloud SDK** (2026-11-04, #5): `ghcr.io/tacplus-dev/tacplus/build:2.5` carries Cloud SDK 549.0.0
  (2025-12), whose kubectl dispatcher and gke-gcloud-auth-plugin are built with Go 1.22 to 1.24 (61 to 82
  govulncheck findings each). This pipeline no longer runs them (#5 pins its own), but other jobs in the image may:
  tacplus-dev/tacplus's to decide.
- **The in-cluster runners registered by tacplus-dev/cloud's gitlab stack** (2026-11-04, #6): the stack already
  registers the VM pools' runners and writes their tokens to Secret Manager (`modules/gitlab`). Registering
  `build` and `control` there too (group runners of tacplus-dev, the tags of `gitlab-runner/runners/`, run untagged
  off) would make the hub's step 7 a plan, and a new token a new version the runner files then pin.
- **A bump script for GitLab Runner** (2026-11-04, #6): a bump is five values in `gitlab-runner/pin.yaml` changed
  together, then `fetch.sh` and the fixture. As `deploymentproxy/bump.sh` does from a tag (#4), a
  `gitlab-runner/bump.sh <chart version>` could resolve the archive's digest from charts.gitlab.io's index and the
  images' digests from the chart's appVersion, then fetch and regenerate the fixture.
  Update 2026-11-13 (#21): the runner and helper images are ours now, so a bump also moves `build:` (commit, branch,
  `base_images`) and rebuilds; see the next-but-one entry for the more frequent Alpine-only bump.
- **A narrower profile than Unconfined for builds** (2026-11-04, #6): rootless BuildKit's build container is
  Unconfined for seccomp and AppArmor. Once tacplus-dev/tacplus#315 settles the build image, a `Localhost` seccomp
  profile allowing only what rootlesskit needs (unshare, mount, the user namespace calls) would replace it, or user
  namespaces (`hostUsers: false`) where GKE supports them for these pods.
- **The admission policy tested against an API server in the tests** (2026-11-04, #6): `ci-pods` was checked by
  hand against envtest's kube-apiserver 1.35 (each refusal, and the build and manager pods admitted); the tests
  check its render only. A test running envtest's kube-apiserver and etcd (pinned like the other tools) would keep
  its CEL honest on every change.
  Update 2026-12-01 (#88): `tests/admission_test.sh` now runs ci's policies on envtest's kube-apiserver 1.36
  (`ci/tools.sh`): `ci-ghcr-cache` in full, and of `ci-pods` a job pod admitted and a privileged one refused. Its other
  refusals (host path, host namespaces, host port, added capability) are one pod each there.
- **Runner managers apart from their jobs** (2026-11-04, #6): the managers and their token Secrets share `ci` with
  the job pods. Job pods hold no Kubernetes token, so they cannot read those Secrets, but the chart's
  `runners.jobNamespace` would put the jobs in a namespace of their own (`ci-jobs`), with the managers' Role there.
- **`ci/security.sh` refusing a partial tool set** (2026-11-08, #16): #16 was filed saying GO-2026-6865 (trivy
  0.76.1's klauspost/compress) was an exception no finding needed; with `ci/tools.sh security`, govulncheck still finds
  `fse.Compress` in trivy 0.76.1 (arm64 and amd64), so the exception stays. The likeliest cause: a run with `bin/*`
  from `ci/tools.sh` without `security` has no `bin/trivy`, so trivy's binary is never scanned and its exceptions look
  stale. The script could take its binaries from ci/tools.sh's list and fail when one is missing, rather than
  scanning whatever `bin/*` holds.
- **The reader key's version from KMS, not `cryptoKeyVersions/1`** (2026-11-11, #19): `github_app_token` signs
  `cryptoKeyVersions/1` of `TACPLUS_READER_KMS_KEY`, the version imported for tacplus-dev/cloud#30. A key imported
  again (a new private key on the app, a rotation) is version 2, and the drift job would sign with the old one until
  this file changes. Reading the key's primary version (`cryptoKeys.get`: likely a viewer's binding beside the
  signer's, tacplus-dev/cloud's) or taking the version from the variable would follow it. Links: #19,
  tacplus-dev/cloud README (The GitHub Apps' keys).

- **Our own GitLab Runner and helper images** (2026-11-12, #21; the hub's decision on #21): upstream's 19.5.3 images
  are built with go1.26.10 and git 2.54.0-r0, and no newer release exists, so #21's interim entries (the three git
  CVEs, GO-2026-6859) run until 2026-11-25. Then: (1) an Artifact Registry repository `ci-images` in `tacplus-dev`,
  from tacplus-dev/cloud's `dev` stack, `cluster-admin-pipeline` its writer, the cluster's nodes its readers; (2) a
  `runner-images` job here (main only, before `plan`, no container runtime): `ci/runner-images.sh` builds
  gitlab-runner and gitlab-runner-helper at v19.5.3 (`33227fd4`) with go1.27.4, x/net v0.62.0 and go-jose v4.1.6,
  assembles each with `crane` on a pinned `alpine:3.24` digest (git 2.54.1-r0, libexpat 2.10.0-r0, miniperl
  5.42.3-r0, openssh 10.3_p1-r2), without docker-machine, and pushes only the digest `pin.yaml` names; the first
  land proves the build reproducible before `pin.yaml` points at it, and `tests/ci_test.sh` pairs those digests with
  the runner commit and cloud's build (one release in both places, 19.5.3). That also drops #9's, #11's and #15's
  entries for these images.
  Done 2026-11-13 (#21): `ci/runner-images.sh`, the `runner-images` job, `pin.yaml`'s `build:` and our digests, the
  security job scanning the job's layouts, `fetch.sh` pairing the release with cloud's; 17 entries removed. The
  first push is the first pipeline on main after cloud's `apply:dev` creates `ci-images`.
- **An Alpine-only bump of our runner images, by script** (2026-11-13, #21): Alpine keeps only each package's latest
  build, so `ci/runner-images.sh` stops reproducing the pinned digests whenever Alpine v3.24 updates a package in
  either image (about weekly), and the nightly gates say so. The bump is mechanical: the new versions into
  `build.packages`, the new digests into `runner:` and `helper:`, the fixture. A `ci/runner-images.sh --bump` (or the
  nightly scan filing it) would rewrite those from its own output, as `deploymentproxy/bump.sh` does, and a land's
  gates prove the new digests on another machine. Until then it is by hand (README, Our GitLab Runner images). The
  image already pushed keeps running meanwhile: the job on main pulls a digest the registry has instead of
  building it. The refusal does not name the changed package. It lists every package in the image, and only
  `build.packages`' direct ones are pinned, so a transitive rebuild has to be found by hand against Alpine's index.
  That happened on 2026-11-20 (nightly scan): libssl3/libcrypto3 went to 3.5.9-r1, built 2026-11-18 23:31Z. A
  recorded package set per image (`pin.yaml`, or a file beside it) would let the refusal say which package changed
  and from what version.
- **GO-2026-6859 in kubectl and gke-gcloud-auth-plugin after 2026-11-25** (2026-11-13, #21): the interim entry
  (CVE-2026-97054) now covers only kubectl v1.34.13 (go1.26.10) and gke-gcloud-auth-plugin 0.5.21 (go1.27.3), no
  release of either with the fix, and it expires on 2026-11-25 as the hub dated it. Before then: a kubectl 1.34
  patch and a Cloud SDK component built with go1.26.11+/go1.27.4, or kubectl built here from its tag with go1.27.4
  (as Trivy is since #21), or a new dated decision.
- **tacplus-dev/cloud's jobs on our helper image** (2026-11-13, #21): cloud's VM runners still pull upstream's
  `gitlab-runner-helper:arm64-v19.5.3` (its `stacks/ci/main.tf` `helper_image`; cloud's PROPOSALS "the jobs' helper
  image built here"). Ours is in `ci-images`, the same release; cloud's VMs would need `ci-images` reader for their
  account. A cloud issue, once the cluster pipeline has pushed it.
- **A render fixture test for a pin change** (2026-11-12, #21): 823eae0 edited `pin.yaml`'s `job:` and the fixture's
  image lines by hand, leaving the `checksum/configmap` annotations helm derives from them stale, so
  `tests/render_test.sh` failed on main until #21 regenerated it. A land runs the gates, so this came in another way;
  `UPDATE=1 tests/render_test.sh` is the only right way to move the fixture.
- **A pin behind its line, said by the gates** (2026-11-15, nightly scan, #22): `deploymentproxy/pin.yaml` declares
  the line 0.2 and pinned v0.2.1 for six days after v0.2.2 (deploymentproxy#14, Jody's no-NetworkPolicy decision)
  was the line's highest patch; nothing here notices, since `fetch.sh --check` only proves the pin consistent with
  itself. deploymentproxy's README (tacplus#180) defines a line as its highest patch, so a check in `validate` (or
  `deploymentproxy/fetch.sh --check`, with the network it already uses) that compares `tag` with the releases of
  `line` and says "behind: v0.2.2" without failing, and the same for `build.lock`'s digest against the CI image's
  `build:2.6` tag, would make the lag visible on every pipeline, and the nightly scan's issue a formality. Links: #22,
  tacplus-dev/deploymentproxy README (Releases), tacplus-dev/tacplus#180.
  Update 2026-11-15 (#24): `build.lock` moved to 2.6.12 (its arm64 image scanned clean of fixed HIGH and CRITICAL
  findings); v2.6.13 was published the same day and `build:2.6` is already its digest, so the pin is behind again.
  Update 2026-11-17 (nightly scan): still on 2.6.12 with v2.6.13 out. That is the right line (2.6, tacplus' newest), so it
  is no pin-rule finding, and the pinned image has no fixed HIGH or CRITICAL finding (Trivy, linux/arm64).
  Update 2026-11-23 (#48): 2.6.13, pinned on 2026-11-22 (#44), had 159 fixed HIGH Debian findings by the next
  night's main pipeline, a day after it was pinned; that `security` failure blocked `apply`, and only a rebuild of
  `build:2.6` on current Debian (20261123-ef62327, not 2.6.14) had their fixes. The build pipeline's report for 3e140de (build:2.6.13) showed 0 findings, so it
  did not warn of this. A "behind" notice, or a relock when `build:2.6` moves, would have caught it a day earlier.
  Update 2026-11-23 (#54): `build:2.6` moved again the same day (to 20261123-57a6521), and since the pin named it as
  `build:2.6@digest`, `fetch.sh --check` turned every full gate red. The pin is now the rebuild's dated tag, which
  never moves, so a move of `build:2.6` no longer fails the gates; it now goes unseen instead, which is what this
  notice would answer. The CI file's `default.image` is still the moving `build:2.6`, so its jobs and the security
  job's scan of `CI_JOB_IMAGE` may run a newer rebuild than `build.lock`'s.
- **A nightly build of this repository in tacplus-dev/build** (2026-11-15, #14): since cloud#26 and looper#113,
  tacplus-dev/build builds a commit of this repository from `build.lock` when a land or a `--build` asks for one, and
  its security checks (osv-scanner, semgrep, trivy, gitleaks …, failing on HIGH/CRITICAL) run with it: main 481c74d
  passed with 0 findings. But only on demand: cloud's `stacks/gitlab/nightly-builds.yaml` lists `looper` alone, so a
  dependency that moves while nothing lands here is seen by the GitLab project's nightly `security` job (our own
  scan) and not by the pipeline's. Filed as tacplus-dev/cloud#33 (bug, open): one entry in that file, in cloud, not
  here. Links: #14, tacplus-dev/cloud#33, tacplus-dev/looper#84.
- **STATE.md's other lines from before main's first green `apply`** (2026-11-16, #26): #26 rewrote the Blocked on
  line and the runners' Known gaps from the hub's comments closing #18 and #25. Still stale, and not settled by those
  comments: Released / deployed (pipeline 3019831835's outcome, 2026-11-02, "not recorded"), "No pipeline has run" and
  what the hub owes after it (the drift job's first mint, cloud#30's proof; the re-pins), "The job has not run in
  GitLab yet (no runner)" under Known vulnerabilities, and the nightly schedule 4547285's state. A run with the hub's
  answers (or a GitLab token) can rewrite them; cluster#8 (open) also reads as done by #24's move to `build:2.6`.
  Links: #18, #25, #8, #26.
- **The build's Trivy config scan: vendored releases and the render fixture counted once** (2026-11-17, nightly
  scan, #28–#31): the build's security checks now scan the Kubernetes manifests too (40 trivy config findings on
  6c4f82e, after 0 before; tacplus-dev/operator#39–#41 the same night). Two kinds of `where` repeat one cause.
  First, the vendored upstream releases (`gitlab-runner/release/`, `deploymentproxy/release/`). They are pinned by
  digest and never edited, and Trivy scans them with upstream's defaults rather than ours: KSV-0015, -0016, -0018,
  -0030 and -0104 are on the chart's template only, and our render sets each of them. Second, the render fixture
  (`tests/fixtures/render/out/`) repeats each finding once per rendered deployment. A way for a repository to name
  its vendored paths (a key in `gates.yaml`, or a `.trivyignore`/skip-dirs that looper-scan reads), so that only
  the render is scanned, would leave one finding per real cause. That is a looper-scan feature
  (tacplus-dev/looper#49, #129); `security-baseline.json` is the interim. Links: #28, #29, #30, #31,
  tacplus-dev/operator#40.
  Update 2026-11-17 (#29): the render's runners have a read-only root filesystem now, so KSV-0014 is gone from
  `tests/fixtures/render/out/20-ci.yaml` (`trivy fs --scanners misconfig` on the tree). It stays on
  `gitlab-runner/release/templates/deployment.yaml`, the chart's defaults, a HIGH finding: a baseline takes only
  MEDIUM and below, and the hub decided no exception for it, so only this feature removes it. The looper-scan of
  #29's run (`tool_trivy` defined but never called) runs no Trivy fs scan at all, which is why the build's report on
  630fc14 has 0 findings; once it runs again, this is the one blocking finding #29 leaves.
  Update 2026-11-18 (nightly scan): it runs again, and KSV-0014 on the chart's template fails main's nightly (#33);
  the 18 MEDIUM/LOW the vendored templates and the render add are #34. tacplus-dev/looper#182 (closed 2026-11-17)
  lets an exception take a `where`, so a scoped entry is now an interim the hub can decide (#33); no
  tacplus-dev/looper issue or roadmap entry asks for skipping vendored paths yet.
  Update 2026-11-18 (#33): the hub decided "fix the scan, no exception": config-scan the render and leave
  `gitlab-runner/release/` out, as "scan what ships". Nothing here can steer the scan, because looper-scan runs
  `trivy fs` on the whole tree and Trivy reads `trivy.yaml`/`.trivyignore` from the job's working directory, not
  from the tree. So the feature is tacplus-dev/looper#190 (a `feature`; it needs a roadmap entry). #33 waits on it,
  and once it lands, this repository names `gitlab-runner/release/` and `deploymentproxy/release/` there.
  Update 2026-11-18 (#34): the render's runners have a 500m CPU limit (KSV-0011 off `20-ci.yaml`); the other 17
  MEDIUM/LOW, the vendored templates' among them, are in `security-baseline.json` per file, the hub's decision.
  Once looper-scan skips vendored paths, their `gitlab-runner/release/` and `deploymentproxy/release/` entries go.
- **deploymentproxy's release naming its user and a CPU limit** (2026-11-17, #31): the render now sets the
  Deployment's `runAsUser`/`runAsGroup` (65532, the image's distroless `USER`) and a 500m CPU limit, which the
  release leaves out, so Trivy's KSV-0011, -0020 and -0021 are off the render but stay on `deploymentproxy/release/`
  (vendored, never edited; the hub's decision on #31 leaves them on the nightly report). A tacplus-dev/deploymentproxy
  release setting both in `config/manager/deployment.yaml` would clear them there too, and render.sh's override could
  go at that bump. KSV-0125 (ghcr.io/tacplus-dev not in Trivy's trusted registries) stays either way: the registry is
  ours. Links: #31, #28.
- **deploymentproxy's ClusterRole without `networkpolicies: [delete]`** (2026-11-17, #28): the rule is there only to
  remove the NetworkPolicies releases before #14 kept in tenant namespaces; it is one of the three grants
  `security-exceptions.yaml`'s KSV-0056 entries accept. Once no tenant namespace holds one (`kubectl
  get networkpolicies -A -l` deploymentproxy's owner label, empty), a tacplus-dev/deploymentproxy release could drop
  it, and `deploymentproxy/bump.sh` to it would take out its two entries (the vendored ClusterRole and the render). No
  deploymentproxy issue asks for it yet. Links: #28, #14, tacplus-dev/looper#182 (the entries per file).
- **osv-scanner and trivy built with otel v1.47.0 instead of GO-2026-6974's exceptions** (2026-11-24, #56): both are
  built here from source with fixed modules (ci/tools.sh, #10's policy), so `go.opentelemetry.io/otel`,
  `otel/trace` (and trivy's `otel/sdk` and exporters) at v1.47.0 would fix the finding before upstream does. #56 took
  the 14-day exceptions the decision (tacplus-dev/roadmap decisions/security-gates-ship-only-2026-11-23.md) names
  instead: one land, now, with no rebuilt scanner in the security job's path. If no release has it by 2026-12-08
  and tacplus-dev/looper#225 has not made CI-tool findings report-only, raise them here rather than renew.
- **The operator's Role checked against its chart** (2026-11-24, #59): `deployment-operator` in `render.sh` is the
  operator chart's `helm/templates/role.yaml` copied by hand (tacplus-dev/operator, its main of 2026-11-24, the fleet stopgap's rules), so a
  new rule there (a kind the generated chart starts shipping) reaches no deployment until someone copies it, and the
  operator's helm apply in `tac-<name>` is Forbidden on it. A pin of the operator's chart here (commit and checksum, as
  deploymentproxy's release) and a render or test comparing the two would say so. The fleet pins the operator by
  commit (fleet-seatrials `images/pins.yaml`), and two deployments may run different ones: which commit the cluster
  follows is a decision. Links: #59, tacplus-dev/fleet-seatrials#76, tacplus-dev/fleet-seatrials#78.
- **No one-release check against tacplus-dev/cloud's runner block** (2026-11-26, #65): `gitlab-runner/fetch.sh
  --check` (the `validate` job) reads `stacks/ci/main.tf` on cloud's main and refuses a `build:` whose version, commit
  or runner SHA-256 is not its `runner` block. tacplus-dev/cloud#113 deletes that block with the runner pools and their
  manager (Jody, 2026-11-25: cut the dead stuff), after which every cluster pipeline fails at `validate`; nothing in
  cloud runs GitLab Runner then, so `pin.yaml`'s `build:` is the only pin. Drop the download and the comparison (keep
  the appVersion checks; `ci/runner-images.sh` still holds the binaries to `runner_sha256`), the README bullet and
  the "cloud's `ci/runner.sh` recipe" wording, the same claim in the comments of `pin.yaml`, `ci/runner-images.sh`
  and `tests/ci_test.sh`, and put The infra runner section in the past tense. It lands before cloud#113, which waits
  on it. Open: whether it waits if cloud keeps its build pool's manager (cloud#113's Q1 option b). Links: #65,
  tacplus-dev/cloud#113.
- **control's concurrent by its worst-case mix** (2026-11-26, #64): `render.sh` holds the room of
  `managers.count` managers (4 x 250m) apart and gives `control` the rest at a report's 200m, 1 since the looper pool
  went (and `nightly`'s manager, #46). But GitLab's `concurrent` caps all of `control`'s jobs, managers included, so at most `concurrent` pods run:
  the tight count is the largest `c` whose worst mix fits (`min(c, managers)` managers at 250m, the rest at 200m), 5 in
  today's 1390m. A change to the counting contract, Jody's; moot if `control` itself goes (tacplus-dev/cloud#114 step
  3), and so is `managers` if the managers moved to the looper VMs with the reports (then `managers.count: 0` gives
  `control` 6). If `control` jobs queue in a busy hour, this or a measured reserve (above) widens it. Links: #64, #53.
  Since #68 the looper pool is back and `control`'s count 17 again; the same overcount applies to its larger room.
- **The looper pool back, counted once** (2026-11-28, #68; tacplus-dev/cloud 9a50d7e): the pool is back (0 to 2) and
  `control`'s `concurrent` counts its whole room again (17), while `infra`'s jobs, which now overflow there too, are
  counted at their full concurrent on the normal pool only. Their overflow and `control`'s share the 2 looper nodes,
  so in a busy hour some of `control`'s 17 may pend the 15 minutes and fail (`infra`'s preempt them, #49). Counting
  `infra`'s jobs once, wherever they land, or measuring the looper nodes' daemonsets (the declined #47 entry below,
  live again: `kubectl describe node -l looper=true`) would tighten it. Links: #68, #47, #49, tacplus-dev/cloud#114.
  Since #60 `render.sh` counts an unprotected fixed runner's overflowing jobs once (`manager`'s: the normal pool's room
  first, the rest in the looper pool's); `infra`, protected, it still counts whole on the normal pool, so an apply is
  never refused room it may need there. Counting `infra`'s the same way would be one condition less in `render.sh`.
- **Blocked on: a closed issue cited as done, not read as stale** (2026-11-28, nightly scan): since #62 (6f4e99c)
  STATE.md's **Blocked on** line cites tacplus-dev/cloud#100 as applied ("cloud's stacks with the `build-light`
  runner's registration and token applied, tacplus-dev/cloud#100"), not as a blocker, yet the nightly's
  `blocked-on.txt` (tacplus-dev/looper#132) lists every issue the line names, so it reads `CLOSED` and asks for a
  stale-line issue every night, a repeat of #62. Either the line cites landed work by its commits (cloud 94a505d,
  a7871d3) and keeps issue numbers for what it waits on, a rule for STATE.md's writers, or the looper's check reads
  only the issues the line waits on (say, those not marked `applied`/`landed`). Links: #62, tacplus-dev/looper#132.
- **The deployment cluster without CI** (2026-11-29, #74): Jody's `decisions/looper-build-vms-2026-11-24.md`
  (point 8, step 6) leaves `dev` holding deployments only, yet every GitLab job is still a pod there through
  `out/20-ci.yaml`'s seven runners, and a stockout of the overflow pool on 2026-11-29 failed cloud's applies and
  seatrials' deploy (#72). Once tacplus-dev/cloud#130's VM runners, with the same tags, run a cloud, a cluster, a
  build and a deploy pipeline green: cloud pauses the in-cluster registrations (the switch, and the way back during a
  soak); then one land here renders no `20-ci.yaml` and drops `gitlab-runner/`, `ci/runner-tokens.sh`, `ci`'s half of
  the policy, its tests, fixture and Trivy entries (`pin.yaml`'s `job:` moving into `build.lock`), with a one-off
  manual, protected `delete-ci` job for what `apply`, which never deletes (#3), leaves behind (the namespace, 5
  PriorityClasses, the `ci-pods` admission policy); cloud deletes the spot and looper pools, and sizes the 3 nodes
  from `kubectl describe nodes` with `ci` gone. Open for Jody: the teardown's form, whether our runner images (#21)
  stay, the soak, the target machine type (and the zonal cluster), and keeping `ci/rollback.sh`. Moots the
  runner-sizing entries above (#25, #36, #41, #42, #46, #49, #51, #53). Links: #74, tacplus-dev/cloud#130.
- **A pooled runner's largest job pod, checked against one node** (2026-11-29, #72): `render.sh` counts a pool's
  room as a sum over its nodes, and never checks that a runner's largest pod (its `*_overwrite_max_allowed` ceilings
  plus its helper) fits on one node beside that node's daemonsets. `infra`'s, which overflows to the looper pool, is
  1500m + 50m = 1550m and 4Gi + 64Mi, above the 1530m that `pool.yaml`'s `looper.daemonsets` estimate (400m) leaves on a
  c4a-standard-2. The estimate is an upper bound, so this is unmeasured, not a known failure: a job raising its CPU to
  the ceiling would pend on a looper node only if the daemonsets really ask more than 380m. A render check (refuse a
  ceiling that does not fit a node of every pool its jobs may land on), with the looper daemonsets measured (the
  entry above), would settle it. Links: #72, tacplus-dev/cloud#129, #47, #68.
- **Every ghcr.io pull on the nodes through the cache, by a containerd mirror** (2026-11-30, #81): #81 runs the
  runners' default job image through tacplus-dev/cloud's pull-through cache of ghcr.io (`gitlab-runner/pin.yaml`'s
  `ghcr_cache`), but most jobs name their own `image:` (tacplus', build's generated CI from each `build.lock`, the
  looper's, fleet-seatrials', cloud's), and each of those is a change in its own repository, which tacplus-dev/cloud#134
  (step 2) files. A containerd registry mirror on the nodes (GKE's `registryHosts`, hosts.toml for `ghcr.io` pointing
  at the cache, GKE 1.34.1-gke.2980000+) would send every ghcr.io pull of every pod through it with no reference
  changed anywhere, and keep pipelines' refs ghcr.io's; it is a cloud (dev stack) change and needs the mirror's
  authentication to Artifact Registry (the node's account) proven. Then `ghcr_cache` here could go. Links: #81,
  tacplus-dev/cloud#134.
  Update 2026-12-01 (#88): moot as a mirror. tacplus-dev/cloud#134 found GKE's mirror gives a host headers, client
  certificates and a CA but no credential, and the cache admits no anonymous read, so containerd would fall back to
  ghcr.io silently. #88 rewrites the reference in the pod instead (the MutatingAdmissionPolicy `ci-ghcr-cache`, `ci`
  only), which covers every job's own `image:` and `services:`.
- **deploymentproxy's image through the ghcr.io cache** (2026-11-30, #81): `deploymentproxy/pin.yaml`'s image is
  ghcr.io's too, pulled by its one Deployment on the normal pool, so at most once a node a version: small next to
  the job images, so #81 left it. The same rewrite in `render.sh` (or the mirror above) would take it off the NAT.
  Links: #81, tacplus-dev/cloud#134.
- **kubectl and the schemas at the cluster's minor, 1.36** (2026-12-01, #88): `ci/tools.sh` pins kubectl v1.34.13
  and `ci/validate.sh` checks against 1.34.0's schemas, while the cluster's release channel (REGULAR) has defaulted to
  1.36 since 2026-10: kubectl 1.34 against a 1.36 API server is outside kubectl's one-minor skew, and kubeconform
  skips ci's MutatingAdmissionPolicy (v1 since 1.36) for want of its schema. What: kubectl v1.36.x and
  `KUBERNETES_VERSION` 1.36.0 (if kubeconform's schema repository has it), the skip dropped, once the cluster's
  version is recorded (`kubectl version` in the plan's log would record it every run). With tacplus-dev/cloud's
  proposal to pin the cluster's GKE version, a floor of 1.36 would keep `ci-ghcr-cache` served. Links: #88.
- **envtest's kube-apiserver and etcd in the security report** (2026-12-01, #88): `tests/admission_test.sh` runs
  them from `bin/` (`ci/tools.sh`), so the security job's govulncheck scans them like every tool the pipeline runs:
  about 60 (kube-apiserver 1.36.2) and 80 (etcd) called advisories with a fix, CI tooling's, reported and never
  failing, which lengthen the report's tooling list. They run only on 127.0.0.1 with throwaway data and no
  credential. If the list buries what matters, either envtest's next patch (1.36.x) or a directory of their own
  outside `bin/` (in the render job's artifacts, out of the scan, with that said in `ci/security.sh`). Links: #88.
- **A Dockerfile's `RUN cargo` through the crates.io proxy too** (2026-12-01, #83): the jobs' crates come through
  tacplus-dev/cloud#136's proxy (`gitlab-runner/crates.sh`), but an image a job builds with rootless BuildKit
  (tacplus-dev/tacplus#315) runs its `RUN cargo` in BuildKit's build container, which does not see the job's Cargo
  config: those crates still cross the Cloud NAT. The Dockerfiles' generator (tacplus) could mount the job's config
  when it exists, `RUN --mount=type=secret,id=cargo-config,target=/usr/local/cargo/config.toml` with the build passing
  `--secret id=cargo-config,src=${CARGO_HOME:-$HOME/.cargo}/config.toml`, so the same probe decides for both. A
  tacplus change, and only worth it if an image built on the cluster runs cargo (none found: code search across
  tacplus-dev returned nothing). Links: #83, tacplus-dev/cloud#136, tacplus-dev/tacplus#315.
- **Go and Maven through their caches past a token's hour, and the rest of them** (2026-12-01, #87): the jobs' Go
  modules and Maven artifacts come through tacplus-dev/cloud#134's Artifact Registry caches
  (`gitlab-runner/packages.sh`), authenticated by the pod's token as the pre_build_script read it, which the metadata
  server gives for an hour at most. Go falls back to proxy.golang.org on the cache's 401 (`GOPROXY=<go>|...`), so a
  longer job only leaves the cache; Maven has no fallback for a mirror, so a Maven build still fetching past the hour
  fails. None runs that long on the cluster today; if one does, a credential helper (Go's `GOAUTH` command, Maven's
  Artifact Registry wagon) would read a fresh token at each fetch. Not covered: Gradle (its own repositories, not
  settings.xml), a job's `mvn -s` of its own, a Dockerfile's `RUN go`/`RUN mvn` under BuildKit (as for cargo, above),
  and `sum.golang.org`'s lookups (small: hashes, not modules). Links: #87, tacplus-dev/cloud#134.
- **The build image's npm tar and .NET findings, and the residual tooling findings** (2026-12-11, cloud#134):
  build 2.6 rebuild `20261211-5dc9ae7` (the pin since its tacplus#1262 backport: tar 7.5.24, .NET without
  dotnet-user-jwts) still fails on 21 shipped HIGH/CRITICAL findings with a fix, all in tar 7.5.24 and fixed only in
  tar 8; `20261209-046d63f` failed on 23. Of those 23,
  22 were in npm's bundled tar 7.5.22 at `usr/local/lib/node_modules/npm/node_modules/tar`. tacplus-dev/tacplus
  can override that copy to >= 8.0.2 in its build image, or take an npm release that ships the fix. npm 12.2.3
  still depends on tar ^7.5.22, and builds 2.7, 2.8 and 20261211-b087e16 still ship npm 11.21.1.
  CVE-2026-128145 is in .NET SDK 10.0.405's dotnet-user-jwts. Take the next SDK servicing release with
  Microsoft.Bcl.Cryptography >= 10.0.16 (11.x fix in 11.0.1). Any other disposition, including an exception,
  is Jody's decision.
  kubectl v1.34.13 still has its 13 formerly excepted findings and 1.34 has no newer patch. v1.36.8 has
  x/net v0.62.0, x/text v0.43.0 and go1.26.11 but still otel v1.41.0 (see “kubectl and the schemas at the
  cluster's minor, 1.36” above). The build image's docker-buildx still has GO-2026-5932 (UNKNOWN severity,
  no fixed release). helm and trivy could be built with x/net v0.64.0 for GO-2026-7051 under the cloud#24
  policy for CI tooling. Links: tacplus-dev/cloud#134.

## Promoted / declined
- **CI jobs fetch crates through tacplus-dev's crates.io proxy, falling back to crates.io** (2026-11-30, #83):
  every crate a Rust gate fetches on the cluster crosses the Cloud NAT, 40% of the bill (tacplus-dev/cloud#134).
  Once tacplus-dev/cloud#136's proxy (a Cargo sparse registry on Cloud Run, internal ingress) is applied, its
  `crates_cache` output is pinned in `gitlab-runner/pin.yaml`, as `ghcr_cache` is (#81). `render.sh` injects one
  `pre_build_script` into every runner: it probes `<url>config.json` (10 s timeout) and, on a 200, appends the
  `[source.crates-io] replace-with` block to `${CARGO_HOME:-$HOME/.cargo}/config.toml`. Otherwise it writes nothing,
  prints one line and the job fetches from crates.io. Tested against a stub both ways. Cargo ignores `[source]` in
  the environment, and the config baked into the image could not fall back. BuildKit `RUN cargo` steps do not see it
  (a tacplus generator change, via a `--secret` mount). If #74 / cloud#130 move the runners to tacplus-ci, the script
  moves with them. Small. Not inherited from cloud#136, which names no approval. Open for Jody: the approach, landing
  before cloud#136 with an empty pin, every runner or the `build*` ones, here or in cloud's VM runners, and BuildKit.
  Links: #83, tacplus-dev/cloud#136, tacplus-dev/cloud#130, #74, #81.
  **Promoted** 2026-11-30: Jody (the ROADMAP links it, f9dc979; the hub, on #83, 2026-12-01); built in #83 as
  proposed, for every runner (`gitlab-runner/crates.sh`), with an empty `crates_cache` a no-op until the dev stack's
  output is pinned. BuildKit's `RUN cargo` is the open entry above.
- **The deployment cluster without CI** (2026-11-29, #74; step 6 of
  `tacplus-dev/roadmap:decisions/looper-build-vms-2026-11-24.md`): once tacplus-dev/cloud#130's VM runners carry
  every tag set and a cloud, a cluster, a build and a deploy pipeline have run green on them, the in-cluster
  registrations are paused for a soak (cloud's `gitlab` stack). After that, one land here stops rendering
  `20-ci.yaml` and removes `gitlab-runner/` (chart, `pin.yaml`, `pool.yaml`, `spot-pool.yaml`, `runners/*`),
  `ci/runner-tokens.sh`, `ci/apply.sh`'s `ci` rollouts, `ci/policy.sh`'s `ci` half, their tests and fixture, and the
  chart's Trivy entries. The CI image's pin moves into `build.lock`. A one-off protected `delete-ci` job (modelled on
  #2) removes the namespace `ci`, its PriorityClasses and the `ci-pods` policy, since `apply` never deletes (#3).
  cloud then deletes the spot and looper pools and the registrations, and the 3 nodes are sized from the
  deployments' measured requests, which replaces #36's reserve entry. Why: a zonal pool's stockout (2026-11-29)
  failed cloud's `security` job, every cloud apply and seatrials' deploy (#72), and the cluster's own pipeline runs
  inside the cluster it applies (#37). The runner-sizing entries above (#25, #36, #41, #42, #46, #49, #51, #53)
  become moot once it lands. Links: #74, tacplus-dev/cloud#130.
  **Promoted** 2026-11-29: Jody (the ROADMAP links it, 8633468). Not built: blocked on tacplus-dev/cloud#130, and the
  design's questions (teardown job, runner images, soak length, machine type, `ci/rollback.sh`) are open on #74.
- **The looper pool out of control's capacity, toleration and policy** (2026-11-26, #64; tacplus-dev/cloud#114 step
  1): cloud deletes the `looper` pool, and `control`'s `concurrent` (17) still counts its 2 nodes, so the overflow would
  pend until `poll_timeout = 900` and fail. First, here: drop `pool.yaml`'s `looper:` block, `control.yaml`'s toleration,
  preferred affinity and `poll_timeout` reason, `render.sh`'s looper room (a missing block already counts 0 nodes, but
  the code is dead), and `ci/policy.sh`'s exception for `control`: no runner or workload tolerates or selects `looper`
  (the key-less `Exists` check stays, for the spot taint). `control` then gets the normal pool's room alone, 2 by
  today's formula; counting that the managers share its `concurrent` (at most 4 of its jobs at 250m) would give 6, a
  change to the count Jody decides. Supersedes #61 and, once built, the looper daemonsets entry above. Links: #64,
  tacplus-dev/cloud#114, #61, #47.
  **Promoted** 2026-11-26: Jody, on #64 (the ROADMAP links it); built in #64 as proposed: `concurrent` 1 by today's
  formula (2 before `nightly`'s manager, #46; the worst-case mix is Open, above), GitLab's default `poll_timeout`, a `looper` block in `pool.yaml` refused.
- **The looper pool's daemonsets, measured** (2026-11-23, #47): `gitlab-runner/pool.yaml`'s `looper.daemonsets`
  (400m and 1Gi a node) is an estimate, the normal pool's whole reserve per node, which also holds kube-system's
  Deployments; `control`'s `concurrent` (17 since #53: 3060m of its 3500m on 2 looper nodes) follows from it. Once a
  looper node is up, `kubectl describe node -l looper=true` (Allocated resources, less the `ci` pods) gives the real
  figure; a smaller one gives `control` more slots. The issue's own estimate was about 18: it counted a report pod at
  550m, where `control`'s defaults (a report's, tacplus-dev/looper#165) are 200m with the helper since #53. If looper pods ask
  more than their defaults in practice (`KUBERNETES_CPU_REQUEST`), the jobs beyond the room pend for 15 minutes and
  fail; the remedy is larger defaults in `control.yaml`, which the count follows.
  **Declined** 2026-11-26: moot; the looper pool is gone (#64; tacplus-dev/cloud#114).
- **The security job fails only on what ships** (2026-11-23, #55; tacplus-dev/looper#225): `ci/security.sh` fails
  on an advisory in CI tooling as on one in what the cluster runs, so a new kubectl or scanner advisory stops every
  land. Each finding gets a `scope` from the scan that made it: `tooling` for govulncheck on `bin/` and Trivy on IMAGE,
  reported (a "CI tooling (reported, never failing)" section and count in the summary) and never `blocking`; `shipped`
  for OSV-Scanner, gitleaks and Trivy on each image the pins deploy, failing as today. Exceptions match both, and a
  problem (a tool that cannot run, an expired exception) still fails (`decisions/security-gates-ship-only-2026-11-23.md`).
  Small: the script, its test, README. Open for Jody: `gitlab-runner/pin.yaml`'s `job:` is the CI image, so as shipped
  a Debian advisory in it still fails cluster's lands; and whether the exceptions that accept only tooling findings
  (kubectl's, gke-gcloud-auth-plugin's) go, since one that expires still fails the job.
  **Promoted** 2026-11-24: Jody's decision (on #55; the org ROADMAP links it); built in #55: `scope` on every finding,
  only a shipped one blocking. The `job:` pin stays shipped (question 1), and the tooling section lists the findings
  that would fail if shipped (question 3); the tooling-only exceptions (question 2) are kept (Open, above).
- **The drift job signs with tacplus-ci's `tacplus-reader`** (2026-11-11, #19): `TACPLUS_READER_KMS_KEY` still
  names jody1-328023's key, and cloud#30 cannot revoke the App's old key or drain jody1-328023 until no signer uses
  it. The new key's version 1 is imported (tacplus-dev/cloud#38, closed). One variable in the pinned file, README's
  runbook and a test, then the hub's re-pin. `ci/drift.sh` mints only when it finds drift, so the proof cloud waits
  on could take weeks; minting every night (or on `drift: none` too) would show it the first night. Approved in the
  hub triage; it needs its ROADMAP.md entry. Links: #19, tacplus-dev/cloud#30, tacplus-dev/cloud#38.
  **Promoted** 2026-11-11: Jody, on #19 (cloud#30); built in #19: the key in tacplus-ci, minted every night.
- **A security report of the pipeline's own** (2026-11-04, nightly scan): no job checks the Go tools `ci/tools.sh`
  builds (yq v4.54.1, kubeconform v0.7.0) for known vulnerabilities, and the README has no "Security checks"
  section, so the nightly scan has no build report to read and runs the auditor itself. Tonight's
  `govulncheck -mode=binary bin/yq` and `bin/kubeconform` found none reachable (yq: 2 in imported packages and 5 in
  required modules, uncalled; kubeconform: 2 in required modules, uncalled). A step in `validate` running
  govulncheck on `bin/`, and a README section saying where its report is, would make that a gate. Links:
  tacplus-dev/looper#49 (the scans), tacplus-dev/roadmap:items/tacplus-security-sweep.md (tacplus's equivalent).
  **Promoted** 2026-11-04: the `security` job (#5).
- **Trivy on the images this pipeline deploys** (2026-11-04, #5; widened 2026-11-05, nightly scan): the security
  job scans the CI image only. The images this pipeline deploys, each by digest, go unscanned: deploymentproxy's
  (`deploymentproxy/pin.yaml`) and GitLab Runner's `runner`, `helper` and `job` (`gitlab-runner/pin.yaml`). A Trivy
  run on each pinned digest in `ci/security.sh`, under the same policy and exceptions, would catch a finding
  published after its release. Tonight's scan, by hand, found the runner 19.5.2 images carrying fixed HIGH and
  CRITICAL findings (#9; the helper's miniperl is CRITICAL), and the `job` image the same Debian findings as the CI
  image (#8). deploymentproxy 0.2.1 was clean. Since no upstream release may have the fix yet, an expiring
  exception is the way to accept one.
  **Promoted** 2026-11-05: Jody, on #9; the `security` job scans each pinned image by digest, for linux/arm64 (#9).
