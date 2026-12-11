# cluster

The only holder of cluster-admin on the shared GKE cluster `dev` (us-central1-a, arm64; the project `tacplus-dev` in
seabeam.net, built by tacplus-dev/cloud; #7). It owns everything cluster-scoped. Fleets deploy their own workloads
into their own namespace, with their own namespace-only account, and never get cluster privilege
(`tacplus-dev/roadmap:decisions/deploymentproxy-2026-11-02.md`).

Design and decision: `tacplus-dev/roadmap:decisions/cluster-pipeline-2026-11-02.md` (tacplus-dev/roadmap#1, approved
by Jody 2026-11-02).

## What it manages

- **deploymentproxy:** its namespace, CRDs, ClusterRole and Deployment, pinned to a release line. The render runs the
  release's Deployment by its image's digest, as the image's own user named in the pod (65532:65532, above 10000)
  and with a CPU limit (500m), which the release leaves out (#31); the rest is the release's.
- **`deployments.yaml`:** one entry per deployment. For each, it applies:
  - the namespace `tac-<deployment>`, labelled `tacplus.dev/deployment=<deployment>`;
  - deploymentproxy's per-deployment Role, if the deployment has an operator;
  - the fleet deploy account's namespace-scoped Role and RoleBinding;
  - the fleet `operator` service account's binding, if it has one (`operator` is optional: test-idp has none);
  - the operator's own Role and RoleBinding (`deployment-operator`, #59), if it has one: with `deployment` set the
    operator's chart renders none and leaves them to this pipeline. Its chart's Role (`helm/templates/role.yaml`),
    each grant within `fleet-deploy`, in `tac-<deployment>` only (deploymentproxy binds it in the tenant namespaces);
  - its deploy account as the reader of its tenant namespaces, if it has an operator: deploymentproxy's config
    `readers.deployments.<deployment>`, the `User` its email names (GKE's name for a Google service account, as in
    `fleet-deploy`'s RoleBinding), which deploymentproxy binds in each tenant namespace to its read-only ClusterRole
    `deploymentproxy-tenant-reader` (`pods`, `pods/log`, `events`: get, list, watch), so that the fleet's pipeline
    can see its tenants come up (fleet-seatrials#85);
  - kernel's TokenReview right (#67): the ClusterRoleBinding `tac-<deployment>-kernel-tokenreview` of the service
    account `kernel` of `tac-<deployment>`, and only it, to the ClusterRole `kernel-tokenreview`
    (`out/06-kernel-tokenreview.yaml`, one for every deployment), which may create `tokenreviews`
    (`authentication.k8s.io`) and nothing else. Kernel verifies its workloads' service-account tokens with the
    TokenReview API, which is cluster-scoped, so the deployment's operator, holding no cluster-wide right, renders
    none (tacplus-dev/operator#3). Not the built-in `system:auth-delegator`, which also grants
    `subjectaccessreviews`: kernel never calls them. `ci/policy.sh` refuses any other ClusterRole or
    ClusterRoleBinding in a deployment's file, and any other rule in the ClusterRole; `apply` checks, once applied,
    that `kubectl auth can-i create tokenreviews.authentication.k8s.io --as system:serviceaccount:tac-<deployment>:kernel`
    answers yes, and fails if not.
- **CI in the cluster** (the namespace `ci`): GitLab Runner with the Kubernetes executor, one runner for builds
  (spot pool), one, `build-report`, for report builds a land's build preempts (spot pool, #42), one, `nightly`, for the nightly
  security fan-out, between the two (spot pool, #46), one for control work (normal pool, its overflow on the looper pool, #47), one, `kick`, for the looper's kicker and plan alone (normal pool,
  #36), one, `manager`, for the looper's managers alone (normal pool, its overflow on the looper pool, #60), one, `build-light`, for tacplus-dev/build's pending, plan and report jobs (normal pool, #51) and one, `infra`, for the cloud, cluster and deploy pipelines (normal pool, its overflow on the looper pool, #68, protected refs only), registered to the tacplus-dev group ([CI in the cluster](#ci-in-the-cluster)).
- **Cluster-scoped objects a fleet's chart needs** (CRDs, ClusterRoles), and only from here. One so far, kernel's
  TokenReview right (above, #67); the render has no general place for others until a fleet needs one (PROPOSALS.md).

The fleet deploy account's Role (`fleet-deploy`) is what a fleet's helm release needs inside `tac-<deployment>`:
its ConfigMaps, Secrets (helm's release state), Services, ServiceAccounts, PVCs, Deployments, StatefulSets, Jobs,
CronJobs, NetworkPolicies, PodDisruptionBudgets, Roles, RoleBindings and Leases; pods read and deleted, events, logs
and quotas read; its `TenantNamespace`s read, never written (#59: a fleet's apply names one deploymentproxy has not
made Ready; only the operator's account creates them). Nothing cluster-scoped (kernel's TokenReview binding is
this pipeline's, not the deploy account's), no `*`, no quota or limit changes, no exec, attach or port-forward
(`ci/policy.sh` refuses any render that breaks that). GKE names the Google account by its email, so the binding's
subject is the User `<account>@<project>.iam.gserviceaccount.com`.

## Layout

| Path | What |
|---|---|
| `deployments.yaml` | The deployments, one entry each. |
| `deploymentproxy/pin.yaml` | deploymentproxy's release: line `0.2`, tag, commit, image by digest, the manifests it applies. |
| `deploymentproxy/release/` | Those manifests as fetched (`deploymentproxy/fetch.sh`), with their `SHA256SUMS`. Never edited. |
| `deploymentproxy/bump.sh` | A bump to a release of the line, from its tag: the pin, the release, the render fixture. |
| `gitlab-runner/pin.yaml` | GitLab Runner's chart (version, archive digest) and its images, the runner's, the helper's and the jobs' default, by digest; tacplus-dev/cloud's caches the jobs use (`ghcr_cache`, `crates_cache`, `package_caches`); the runner's and the helper's recipe (`build:`, ours: [Our GitLab Runner images](#our-gitlab-runner-images)). |
| `gitlab-runner/release/` | The chart as fetched (`gitlab-runner/fetch.sh`), with its `SHA256SUMS`. Never edited. |
| `gitlab-runner/values.yaml` | The chart's values every runner shares: the runner manager's pod, its Role in `ci`, its placement. |
| `gitlab-runner/runners/<runner>.yaml` | One runner each (`build`, `build-light`, `build-report`, `control`, `infra`, `kick`, `manager`, `nightly`): its tags, whether it takes protected refs only, its token's Secret Manager version, its jobs' `config.toml`. |
| `gitlab-runner/crates.sh` | Every runner's `pre_build_script` (`render.sh` puts it in): the job's crates through tacplus-dev/cloud's crates.io proxy, from crates.io when it does not answer ([CI in the cluster](#ci-in-the-cluster)). |
| `gitlab-runner/packages.sh` | Every runner's `pre_build_script` after `crates.sh`: the job's Go modules and Maven artifacts through tacplus-dev/cloud's Artifact Registry caches, from upstream when they do not answer ([CI in the cluster](#ci-in-the-cluster)). |
| `render.sh` | The render: `out/00-deploymentproxy.yaml`, `out/05-storage.yaml` (the default StorageClass, Hyperdisk Balanced: what C4A nodes attach), `out/06-kernel-tokenreview.yaml` (kernel's TokenReview ClusterRole, #67), `out/10-deployment-<name>.yaml` for each entry, `out/20-ci.yaml`. |
| `ci/gitlab-project.gitlab-ci.yml` | The GitLab project's `.gitlab-ci.yml`, with `CLUSTER_COMMIT` set (`ci/pin.sh`). |
| `ci/*.sh` | The jobs' scripts: `runner-images`, `policy`, `validate`, `security`, `plan`, `apply` (with `runner-tokens`), `delete-deployment`, `drift`; `rollback` (the way back without a runner: Rolling back, below); `lib.sh` (credentials); `tools.sh` (the pinned tools). |
| `build.lock`, `gates.yaml` | The build image by digest (the CI image), and the gates run in it (How a change reaches the cluster, below). |
| `security-exceptions.yaml` | The security findings accepted, each until its expiry (Security checks, below). |
| `security-baseline.json` | The MEDIUM and LOW findings looper-scan's nightly takes as baselined, not new (`looper-scan baseline` writes it): the GitLab Runner chart's entrypoint ConfigMap, KSV-01010 (#30); the RBAC granted by design, KSV-0048, KSV-0049 and KSV-0113 (#28); KSV-0125 on our own registries, the runners' uid and gid (KSV-0020, -0021, the runner image's user 100), and the vendored releases' templates scanned with upstream's defaults (KSV-0011, -0015, -0016, -0018, -0020, -0021, -0030, -0104), until looper-scan can skip vendored paths (#34). |
| `tests/` | The tests (`ci/checks.sh` runs them all), their fixtures and stubs. |

## How it runs

The code lives here. CI runs on GitLab, in the project `tacplus-dev/cluster` (88422580), the fleet-seatrials
pattern: the project carries only its `.gitlab-ci.yml`, which is `ci/gitlab-project.gitlab-ci.yml` from here with
`CLUSTER_COMMIT` set to the commit of this repository it renders and applies. Every job fetches this repository at
that commit (it is public: no credential).

- **Identity:** the Google service account `cluster-admin-pipeline@tacplus-dev.iam.gserviceaccount.com`, through
  Workload Identity Federation (pool `gitlab-com`, provider `tacplus-dev-cluster`, in the project `tacplus-dev`:
  `attribute.project_path` = `tacplus-dev/cluster`, protected `main` only). No keys.
- **Runner:** the in-cluster runner `infra` (tag `cluster`; [The infra runner](#the-infra-runner)), protected refs
  only, each job a pod with no Google account; until the hub's switch-over, a project runner of the same tag with a
  fresh VM per job and no GCP account on the VM. Every job is tagged for it.

| Job | When | What |
|---|---|---|
| `render` | every push and merge request | Builds or fetches the pinned tools (`ci/tools.sh`: yq, kubeconform, helm, crane, kubectl, gke-gcloud-auth-plugin, gitleaks, and envtest's kube-apiserver and etcd for `tests/admission_test.sh`), checks the project's `.gitlab-ci.yml` is this repository's with only `CLUSTER_COMMIT` set (`ci/pin.sh --check`), renders into `out/`. |
| `runner-images` | every push and merge request, and the nightly schedule | Our GitLab Runner runner and helper images ([below](#our-gitlab-runner-images), `ci/runner-images.sh`), refused unless each is `gitlab-runner/pin.yaml`'s digest. On main, as `cluster-admin-pipeline`: an image `ci-images` has is pulled, any other built and pushed. Its images are the artifact `src/images/` the `security` job scans; `plan` waits for it. |
| `validate` | every push and merge request | kubeconform and `ci/policy.sh` on `out/`, `deploymentproxy/release` against its release and `gitlab-runner/release` against its chart and images (each `fetch.sh --check`), the tests. |
| `security` | every pipeline: every push and merge request, and the nightly schedule | The security checks (below). Fails the pipeline on a secret or an unaccepted HIGH or CRITICAL finding with a fix in what ships (CI tooling's are reported, never failing); `plan`, so `apply`, waits for it. Its report is the artifact `src/security/`. |
| `plan` | main (push, web, API) | `kubectl diff` against `dev`, then per unit (deploymentproxy, each deployment, `ci`) what is added, changed or removed; a deployment whose entry is gone is listed as kept. Saves the render it diffed and its summary (`plan.txt`). |
| `apply` | main, **automatically** once `plan` succeeds, protected environment `cluster`; not in a deletion pipeline | Applies the render `plan` saved: plans again, then applies server-side, then writes the runners' tokens from Secret Manager (`ci/runner-tokens.sh`), then waits for deploymentproxy and the runners, first restarting any an earlier rollout left at `ProgressDeadlineExceeded` (#58: its pod template unchanged, nothing else rolls it, and `rollout status` fails on it at once). Never deletes or prunes. A failed apply fails the pipeline. |
| `DELETE deployment: removes tac-<DELETE_DEPLOYMENT> and every tenant namespace (data loss)` | a deletion pipeline only (below), **manual**, protected environment `cluster` (Jody only) | Deletes the deployment `DELETE_DEPLOYMENT`: `tac-<name>` and its tenant namespaces (`ci/delete-deployment.sh`). |
| `drift` | the nightly schedule | `plan`, then the tacplus-reader app's token, minted every night (below, What the hub does, step 5); if anything differs, an issue here (one open at a time; a new drift is a comment). Never applies. |

The cluster jobs run only on main, because Workload Identity Federation admits only this project's protected main:
a merge request gets `render`, `runner-images` (which builds, and pushes nothing), `validate` and `security`, and its
`plan`, then `apply`, run once it is merged.
Until the hub's steps below are done, `plan` stops with `kube: no cluster grant yet` (or GCP's refusal, saying so).

### How a change reaches the cluster

1. A pull request here (to `deployments.yaml`, the pin, the render); the tests run as its gates (the looper's land, or
   `gates.yaml`'s `full`: `ci/tools.sh`, the render, `ci/validate.sh out` and `ci/checks.sh`). They run in the image
   `build.lock` pins by digest, the CI image, with no Docker: tacplus-dev/build builds a commit only from that pin
   (looper#71). To move it, change `build.lock` and `gitlab-runner/pin.yaml`'s `job:` together, of the CI file's
   line, by a tag that names only that digest: a rebuild's dated tag (`build:20261126-57a6521`) or a patch tag
   (`build:2.6.N`), never the line's tag `build:2.6`, which tacplus moves on every rebuild (#54; `tests/ci_test.sh`
   refuses either): a new digest is a change like any other, landed on the full gates.
2. Once it is merged, a merge request in the GitLab project setting `.gitlab-ci.yml` to `ci/pin.sh <commit>`'s
   output, for that commit of main: `render` and `validate` run on it.
3. Merged there, the pipeline on main runs `plan`, then `apply` of what it planned. Nobody plays it.

Outside production nothing waits for a person (Jody, `tacplus-dev/roadmap:decisions/deterministic-deployments-2026-11-02.md`,
addendum): this cluster is not production, so `apply` has no manual gate; the review is the pull request's, and the
plan is in the pipeline's log for anyone to read. The production cluster (`PRODUCTION.md`) will have its own
pipeline, where `apply` is a protected manual job that only Jody plays. Deleting a deployment is not an approval but
intent: it stays a deletion pipeline, started on purpose (below), never automatic.

### Adding a deployment

A pull request adding its entry to `deployments.yaml` (the file says what each field is):

```yaml
  - name: <deployment>            # at most 16 characters of [a-z0-9-], starting with a letter
    deployAccount: <name>-deploy@tacplus-dev.iam.gserviceaccount.com
    operator: operator            # optional: none, no deploymentproxy Role and no operator binding
    gitlabProject: tacplus-dev/fleet-<fleet>
    quota: {}                     # deploymentproxy's default; or e.g. {pods: "50"}, quantities quoted
```

`tests/render_test.sh` and `ci/policy.sh` check it. Then the pin (above), the plan and the apply. The fleet's
deploy account also needs, in IAM, to get the cluster's credentials (`roles/container.clusterViewer`): that is the
fleet's setup, not this pipeline's.

### Deleting a deployment

Removing its entry deletes nothing: `plan` lists it as removed and kept. Deleting it, and its tenants' data with it,
takes a pipeline of its own, a **deletion pipeline**: no push, merge request, schedule or plain run has the deletion
job, and a deletion pipeline has no `apply`.

1. The entry removed from `deployments.yaml`, the pin, and the `apply` of it (the job refuses a deployment
   `deployments.yaml` still lists: the next apply would recreate it).
2. Jody runs a pipeline on `main` with two variables, both the deployment's name: `DELETE_DEPLOYMENT=<name>` and
   `DELETE_CONFIRM=<name>`, the second typed again to confirm. From the web form (Build > Pipelines > Run pipeline,
   branch `main`, the two variables), or the API:

   ```sh
   glab api -X POST projects/88422580/pipeline -f ref=main \
     -f 'variables[][key]=DELETE_DEPLOYMENT' -f 'variables[][value]=<name>' \
     -f 'variables[][key]=DELETE_CONFIRM' -f 'variables[][value]=<name>'
   ```

3. That pipeline runs `render`, `validate` and `plan`, and has the manual job `DELETE deployment: removes
   tac-<DELETE_DEPLOYMENT> and every tenant namespace (data loss)`, in the protected environment `cluster`. With
   `DELETE_CONFIRM` missing or different, it has no such job. Jody plays it: it deletes `tac-<name>`, then whatever
   tenant namespace of it deploymentproxy left, then its kernel's ClusterRoleBinding `tac-<name>-kernel-tokenreview`
   (#67; the ClusterRole, every deployment's, stays).

`ci/delete-deployment.sh` checks again that `DELETE_CONFIRM` is `DELETE_DEPLOYMENT`, and refuses a namespace, or a
ClusterRoleBinding of that name, not labelled as that deployment's, before it deletes anything. Never set either variable as a project or group variable.

### Bumping deploymentproxy

Run `deploymentproxy/bump.sh <tag>` (a release of the pinned line, e.g. `v0.2.2`), and nothing else. From the tag
alone it resolves the commit and the image's digest, refuses an image not built from that commit (its
`org.opencontainers.image.revision` and `version` labels), rewrites `tag`, `commit` and `image` in `pin.yaml`, runs
`deploymentproxy/fetch.sh` (which checks both again and rewrites `release/` and its `SHA256SUMS`) and regenerates
the render fixture (`tests/fixtures/render/out`), which has the release's manifests in it. On any refusal it leaves
the tree as it was. Its diff (`pin.yaml`, `release/`, the fixture) is the pull request; review it there, where the
checks run as its gates (`tests/bump_test.sh` tests the script against a fixture release).

### What the hub does

Before the first pipeline:

1. **The runner:** a project runner registered to `tacplus-dev/cluster` only, tag `cluster`, VMs used once, with
   no Google account; group runners off on the project. Until step 7's `infra` takes over, when group runners go on
   (it is one) and the VM runner is paused; it is gone since tacplus-dev/cloud#113 (The infra runner, below).
2. **The project:** `main` protected; the protected environment `cluster`, deployable by Jody and by the account
   whose merges start the pipelines on main (the hub's): GitLab runs an automatic job in a protected environment only
   for a pipeline started by one of its deployers, so `apply` fails for anyone else's; pipeline variables allowed to the Owner role only (Settings > CI/CD > Variables, "Minimum role to use pipeline
   variables"), for a deletion pipeline's two; `.gitlab-ci.yml` from `ci/pin.sh <commit of main>`;
   `tacplus-looper-bot` a member with the Reporter role, so the looper's recap reads this project's pipelines and
   jobs (it gets a 404 without it; #18).
3. **Its variables** (protected, never group variables): `GCP_WIF_PROVIDER`
   (`projects/1038314073791/locations/global/workloadIdentityPools/gitlab-com/providers/tacplus-dev-cluster`), and
   for `drift`, `TACPLUS_READER_APP_ID` and `TACPLUS_READER_INSTALLATION_ID`.
4. **The cluster grant:** `cluster-admin-pipeline` may get the cluster's credentials (IAM
   `roles/container.clusterViewer` on `tacplus-dev`, tacplus-dev/cloud's) and is cluster-admin on `dev` (a
   ClusterRoleBinding of `cluster-admin` to the User `cluster-admin-pipeline@tacplus-dev.iam.gserviceaccount.com`).
5. **The drift issue:** the tacplus-reader app installed on `tacplus-dev/cluster` with Issues read and write, and
   this project's federated principal (through `tacplus-dev-cluster`, step 3) allowed to sign with the app's KMS key
   `tacplus-reader` in `tacplus-ci` (key ring `looper`, us-central1; version 1, imported), `roles/cloudkms.signer`:
   tacplus-dev/cloud's ci stack binds it (its README, The GitHub Apps' keys; #19), so no `TACPLUS_READER_SA` is
   set. `drift` mints its token every night, drift or not, and says so: `drift: a tacplus-reader token minted
   through projects/tacplus-ci/...`. Until the key and its binding hold, `drift` fails, saying which refused. The key
   is the pinned file's `TACPLUS_READER_KMS_KEY`: a new one reaches the job when the hub re-pins (step 2).
6. **The schedule:** nightly, on main.
7. **The in-cluster runners** ([CI in the cluster](#ci-in-the-cluster)): each runner of `gitlab-runner/runners/`
   created in GitLab as a **group runner of tacplus-dev** with its `tacplus.tags`, "run untagged jobs" off and, where
   its file says `tacplus.protected: true` (`infra`), protected refs only (the access level `ref_protected`), its
   authentication token (`glrt-...`) stored as the version of the Secret Manager secret its `tacplus.token` names
   (`gitlab-runner-build`, `gitlab-runner-build-light`, `gitlab-runner-build-report`, `gitlab-runner-control`, `gitlab-runner-infra`, `gitlab-runner-kick`, `gitlab-runner-manager` and `gitlab-runner-nightly` in `tacplus-dev`, version 1: tacplus-dev/cloud's
   `dev` stack makes them), and `cluster-admin-pipeline` allowed to read those secrets
   (`roles/secretmanager.secretAccessor` on each). The runners are GitLab's
   58541760 (`build`) and 58541761 (`control`), registered paused (#18), and `infra`, which tacplus-dev/cloud's
   `gitlab` stack registers paused and whose token it writes as `gitlab-runner-infra`'s version 1 itself (cloud#64:
   no person or agent copies a token; #25; [The infra runner](#the-infra-runner) says how it is switched on), and
   `kick`, which that stack registers unpaused and whose token it writes as `gitlab-runner-kick`'s version 1
   (tacplus-dev/cloud#81; #36: it takes jobs once tacplus-dev/looper tags `.control` `arm64, kick`), and
   `build-report` (#42), registered and written the same way (tacplus-dev/cloud#93), unpaused (no job carries `build-report` until the
   next step); then tacplus-dev/build's project variable `BUILD_REPORT_TAGS` set to `arm64, build-report`, once
   `apply` has run the runner, and `BUILD_POOL_NODES` to the spot pool's nodes whenever that changes
   (tacplus-dev/looper#209); and `build-light` (#51), registered and written the same way (tacplus-dev/cloud#100),
   unpaused (no job carries `build-light` until tacplus-dev/looper's `ci/build.gitlab-ci.yml` tags pending, plan and
   the reports so and tacplus-dev/cloud bumps its copy, once `apply` has run the runner); `nightly` (#46), tags
   `arm64, build-nightly`, registered and written the same way (tacplus-dev/cloud#116, its token as
   `gitlab-runner-nightly`'s version 1), unpaused (no job carries `build-nightly` until tacplus-dev/build's
   `BUILD_NIGHTLY_TAGS` is `arm64, build-nightly`, tacplus-dev/looper#220, once `apply` has run the runner); and
   `manager` (#60), registered and written the same way (tacplus-dev/cloud#106), before the render that runs it (#51's
   lesson: an apply whose runner has no token's secret fails), no job carrying `manager` until tacplus-dev/looper#236
   tags its managers so, once `apply` has run the runner;
   tacplus-dev/build's scheduled jobs need
   `build` unpaused once `apply` has written its token. A new token is a new version
   and a pull request moving `tacplus.token` to it. Until every runner's version is readable, `apply` fails after
   applying the rest, saying `runner-tokens: Secret Manager refused <version>`.
8. **The pools:** the spot pool labelled `spot=true` and tainted `spot=true:NoSchedule` (tacplus-dev/cloud#7's
   answer; tacplus-dev/cloud's `dev` stack makes them so), the looper pool (on demand, autoscaling 0 to 2) labelled
   `looper=true` and tainted `looper=true:NoSchedule` (tacplus-dev/cloud#95; gone with #64, back since cloud 9a50d7e, #68), the normal pool neither; Workload Identity on the cluster and its pools (`GKE_METADATA`), and NetworkPolicy enforced (Dataplane V2, as
   tacplus-dev/cloud's `dev` cluster has), for the `ci` namespace's NetworkPolicy to hold.

9. **Our runner images' registry** (#21): tacplus-dev/cloud's `dev` stack applied with `ci-images`
   (tacplus-dev/cloud#45: `us-central1-docker.pkg.dev/tacplus-dev/ci-images`, `cluster-admin-pipeline` its only
   writer, the nodes' `gke-nodes` its reader), and `.gitlab-ci.yml` re-pinned (step 2) to a commit with the
   `runner-images` job. Until then `runner-images` fails on main (the registry refuses it), and `plan` waits.

Then a pipeline on main: `render`, `runner-images`, `validate`, `security`, `plan` and `apply` green.

**The move from `tacplus` to `dev`** (#7; `tacplus-dev/roadmap:decisions/only-vms-are-k8s-nodes-2026-11-04.md`,
addendum "a new cluster in seabeam.net"), in order: the hub sets `GCP_WIF_PROVIDER` to the provider above; the
change retargeting this repository (`GCP_PROJECT`, `CLUSTER`, `GCP_DEPLOY_SA`, seatrials' `deployAccount`, the
runners' tokens) lands; the hub re-pins `.gitlab-ci.yml`; the pipeline on main applies to `dev`. The old cluster
`tacplus` in `jody1-328023` is then unused, and Jody deletes it.

### The first apply

1. The `plan` of the pipeline on main: deploymentproxy (namespace, CRD, RBAC, ConfigMap, Deployment) and
   `seatrials` (`tac-seatrials`, its two Roles and RoleBindings), all added; nothing else.
2. `apply`, after it: it plans again on the cluster as it is, applies, and waits for deploymentproxy to roll out.
3. Run the pipeline again (web): `plan` says `no difference`, and `apply` changes nothing.

### Rolling back

A change to the runners can take down the runner that deploys it: this pipeline runs on `infra`, in the cluster
(#37: e246907's runners failed every job at once, `infra`'s too, and only the paused VM runner could apply the
rollback). So the way back needs no runner in the cluster:

1. **Re-pin** the GitLab project to the last good commit of main (`ci/pin.sh <commit>`, What the hub does, step 2),
   so no pipeline applies the broken one again. If `infra` still runs jobs, that pipeline's `apply` is the rollback.
2. **If it does not:** from Cloud Shell, or anywhere gcloud is signed in as someone who is cluster-admin on `dev`
   (Jody), in a checkout of main: `ci/rollback.sh <commit>`. It fetches that commit, builds its pinned tools,
   renders, checks the policy and applies it as `apply` does (the plan, the apply, the runners' tokens, the rollouts
   waited for), with no runner and no GitLab. Like `apply`, it never deletes. A runner's old pods finish the jobs
   they run (`terminationGracePeriodSeconds`) while the new ones start.

`ci/policy.sh` keeps the failure #37 found out of the render: a runner manager on a read-only root filesystem must
have a writable emptyDir wherever GitLab Runner writes (`/tmp`, or its `TMPDIR`, for each job's log buffer; its home;
its config). No check here starts a job; a runner change is proven by the first job it takes after `apply`.

### Locally

```sh
ci/tools.sh && export PATH=$PWD/bin:$PATH   # the pinned tools into bin/ (needs go, curl)
./render.sh && ci/validate.sh out           # the render, kubeconform, the policy, deploymentproxy's release
ci/checks.sh                                # the tests
ci/tools.sh security && ci/security.sh . ghcr.io/tacplus-dev/tacplus/build:2.6 bin/*   # the security checks
```

## CI in the cluster

The tacplus-dev group's CI jobs run in the cluster, each as a pod of GitLab Runner's Kubernetes executor, in the
namespace `ci` (Jody, `tacplus-dev/roadmap:decisions/only-vms-are-k8s-nodes-2026-11-04.md` and its addendum; #6).
This pipeline applies it like the rest, from `out/20-ci.yaml`: GitLab's own chart (`gitlab-runner/release`, chart
0.95.0, GitLab Runner 19.6.0), rendered by `helm template` with `gitlab-runner/values.yaml` and one file per runner.
The chart is pinned by the SHA-256 of its archive, and the runner, helper and default job images by digest
(`gitlab-runner/pin.yaml`); nothing resolves a moving tag or "latest". The default job image is ghcr.io's
(`job:`), run through tacplus-dev/cloud's pull-through cache of ghcr.io (`ghcr_cache:`, the dev stack's output
`ghcr_cache`, tacplus-dev/cloud#134): `ghcr.io/<path>@sha256:<d>` as `<ghcr_cache>/<path>@sha256:<d>`, the same
manifest from an Artifact Registry remote repository the nodes reach over Private Google Access, so a job pod on a
fresh spot node never pulls its 2–3 GiB through the Cloud NAT (#81). The images the pipelines name themselves (each
repository's `image:` and `services:`, `build.lock`'s, tacplus-dev/build's generated CI) go the same way, with no
repository's reference changed (#88): the cluster's MutatingAdmissionPolicy `ci-ghcr-cache` rewrites every pod's
container and init container image in `ci` from `ghcr.io/<path>[:tag][@digest]` to `<ghcr_cache>/<path>[:tag][@digest]`
before the kubelet pulls it, and leaves any other image, and what a job reads itself (`CI_JOB_IMAGE`, which the
security job's Trivy pulls from ghcr.io anonymously), as it is. GKE's containerd mirror of ghcr.io would not do: it
gives a mirror no credential, and the cache admits no anonymous read (tacplus-dev/cloud#134). A tag through the
cache is ghcr.io's as of at most an hour ago (Artifact Registry refreshes a tag older than that from upstream); a
digest is the same manifest. The policy is Kubernetes 1.36's v1 API (the cluster's release channel, REGULAR, has
defaulted to 1.36 since 2026-10): a cluster that does not serve it fails the plan's server-side diff, before anything
is applied, and
`tests/admission_test.sh` runs it on a 1.36 API server (envtest's, `ci/tools.sh`). The jobs' pull policy is left as it is: GitLab Runner sets one for all of a job's images, by tag or by
digest, so `if-not-present` would keep a stale image under a moving tag; under `always` a node that holds the
image's layers fetches only its manifest again (containerd skips the blobs it has).

Every job's crates come through tacplus-dev/cloud's crates.io proxy (`crates_cache:`, the dev stack's output
`crates_cache`, tacplus-dev/cloud#136; #83), a Cargo sparse registry on Cloud Run with internal ingress that the pods
reach over Private Google Access, so off the Cloud NAT. Cargo reads `[source]` from a config file only, never the
environment, so `render.sh` puts `gitlab-runner/crates.sh`, the pinned URL in it, into every runner's `config.toml`
as its `pre_build_script`, whatever the repository. Before the job's own script, it probes `<url>config.json` (10 s at
most: a cold start takes a few). On a registry's answer, it appends `[source.crates-io] replace-with =
"tacplus-crates"` to `${CARGO_HOME:-$HOME/.cargo}/config.toml` (or `$CI_BUILDS_DIR/.cargo/config.toml`, above the
checkout, when that is not writable), between two marker lines, and the job's log shows ``Updating `tacplus-crates`
index``. On anything else (the proxy down, no `curl` nor `wget` in the image), it writes none and prints
`crates.io proxy <url> unreachable: crates from crates.io`, and Cargo fetches from crates.io: a job never fails for
the proxy. A marked block a cache restored is removed first, and a config that replaces crates-io itself (vendored
crates) is left as it is. An empty `crates_cache` puts no script in. Not covered: a Dockerfile's `RUN cargo` in a
rootless BuildKit build, whose build container does not see the job's Cargo config (PROPOSALS.md). There is no
Docker-in-Docker here (`ci-pods` refuses a privileged pod).

Every job's Go modules and Maven artifacts come through tacplus-dev/cloud's Artifact Registry remote repositories of
proxy.golang.org and Maven Central (`package_caches:`, `go` and `maven`, the dev stack's output `package_caches`,
tacplus-dev/cloud#134; #87), in the cluster's region over Private Google Access, so off the Cloud NAT. Their readers
are the pods of the namespace `ci` by Workload Identity, never the nodes' account, so `gitlab-runner/packages.sh`,
after `crates.sh` in every runner's `pre_build_script`, takes the pod's own token from the metadata server and
probes each cache with it (10 s at most) on a file every build fetches (`golang.org/x/mod`'s v0.20.0 `.mod`,
`maven-clean-plugin` 3.2.0's POM). Go's answering, it exports `GOPROXY=<go>|https://proxy.golang.org,direct` (`|`:
any error of the cache, a token expired in a long job, falls back too) and `NETRC`, a new file (mode 600) with
`machine <host> login oauth2accesstoken password <token>` before the job's own netrc. Maven's answering, it writes
`$HOME/.m2/settings.xml`, a mirror of `central` to `<maven>` with the same credentials. On anything else it exports
or writes none and prints one line (`Go cache <url> unreachable: modules from proxy.golang.org`, `Maven cache <url>
unreachable: artifacts from Maven Central`, or no token): a job never fails for a cache, and the token is never in
its log. A job's own `GOPROXY` (not proxy.golang.org's default) and its own `settings.xml` are left as they are; one
this script wrote is replaced, or removed with the cache down. An empty URL is no cache; both empty put no script in.
Not covered: a Maven build fetching past its token's hour, Gradle, a Dockerfile's `RUN go` or `RUN mvn` under
BuildKit (PROPOSALS.md).

| Runner | Tags | Its jobs' pods | Default requests / limits | Ceiling a job may raise them to |
|---|---|---|---|---|
| `build` | `arm64`, `build` | the spot pool only: node selector `spot=true`, toleration `spot=true:NoSchedule` | CPU 1 / 3, memory 4Gi / 8Gi | CPU 3500m, memory 12Gi (a c4a-standard-4) |
| `build-report` | `arm64`, `build-report` (tacplus-dev/build's report builds: every build but a manager's land, `BUILD_REPORT_TAGS`; #42) | as `build`, at the PriorityClass `build-report`: a land's build preempts them | as `build` | as `build` |
| `nightly` | `arm64`, `build-nightly` (tacplus-dev/build's nightly, its security fan-out above all: `BUILD_NIGHTLY_TAGS`; #46) | as `build`, at the PriorityClass `build-nightly`: it preempts a report build, a land's build preempts it | as `build` | as `build` (a nightly's CodeQL asks 3500m / 12Gi, tacplus-dev/looper#189) |
| `control` | `arm64`, `control` (the looper's reports, scans; its managers have `manager`, #60) | at the PriorityClass `control-job`: `infra`'s and `kick`'s jobs preempt them (#49); the normal pool, its overflow on the looper pool (#47): a toleration `looper=true:NoSchedule` and a preferred node affinity for nodes without `looper=true`; no spot toleration, a required node affinity refusing `spot=true` and `cloud.google.com/gke-spot=true` | CPU 150m / 1, memory 512Mi / 2Gi | CPU 1500m, memory 4Gi |
| `infra` | `cloud`, `cluster`, `deploy` (tacplus-dev/cloud's, this pipeline, fleet-seatrials' deploy), **protected refs only** | as `control`: the normal pool, its overflow on the looper pool (#68: on 2026-11-27 cloud's jobs timed out Pending on the normal nodes beside seatrials' pods), waiting up to 15 minutes (`poll_timeout`) for a node from 0 | CPU 500m / 1500m, memory 1Gi / 4Gi | CPU 1500m, memory 4Gi |
| `kick` | `arm64`, `kick` (the looper's kicker and plan, its `.control` jobs; #36) | the normal pool only: as `control`, without the looper toleration | CPU 50m / 1, memory 256Mi / 2Gi (the looper's `.control` requests, #39) | CPU 1500m, memory 4Gi |
| `manager` | `arm64`, `manager` (the looper's managers, its `.manager` jobs: tacplus-dev/looper#236; #60), never `control`, which would fill its slots with reports | as `control`, at no PriorityClass (0): `infra`'s and `kick`'s jobs never preempt them | CPU 250m / 1, memory 256Mi / 2Gi (a manager's, tacplus-dev/looper#229) | CPU 1500m, memory 4Gi |
| `build-light` | `arm64`, `build-light` (tacplus-dev/build's `pending`, `plan`, `report-pass` and `report-fail`: `looper-build` in the looper image, seconds to a minute; #51), never `build`, which would bring the gates and security jobs here | the normal pool only: as `control`, without the looper toleration | as `kick` | as `kick` |

**How many jobs at once** (`concurrent`): `infra` 4, `kick` 2, `build-light` 4 and `manager` 8, fixed; `nightly` 4, fixed, half
the spot pool's room (#46: the nightly runs a few repositories at a time and leaves the rest of the pool to the report
builds it would otherwise evict all night; the render refuses it beyond the room); `build` and `build-report` each as many as
the spot pool holds of its largest job (`concurrent: pool`, #41), which `render.sh` counts from
`gitlab-runner/spot-pool.yaml` (its machine type and max nodes, a node's allocatable less its daemonsets) per node, by
the job's ceilings (a tacplus gate raises its requests to them, 3500m / 12Gi) and the helper's requests: one a node,
8 today, so no pod waits past `poll_timeout` for room that does not exist (the hub's decision on #41, 2026-11-23;
counting the defaults, 3 a node, would over-commit whole-node gates). Each counts the whole pool, since a land's build
preempts a report build (#42). `tests/spot_pool_test.sh` holds the machine type and `max_nodes` to tacplus-dev/cloud's
stacks/dev on cloud's main, so a larger pool there turns this repository's gates red until `spot-pool.yaml` follows,
and the count with it. `manager` 8 (#60): the peak #60 saw (7 managers at once, 2026-11-24) and a spare, not one a
repository with a manager (31), since most managers idle out; its jobs, like `control`'s, prefer the normal pool and
overflow onto the looper pool, so `render.sh` counts them first, in the normal pool's room as many as it holds (4 of
300m with the helper today) and the rest in the looper pool's at its max nodes, says in the render how many the normal
pool holds, and refuses a count the two cannot hold. `control` as many as the normal pool has
room for (`concurrent: pool`, #36), which `render.sh` counts from `gitlab-runner/pool.yaml` (its nodes, a node's
allocatable, a reserve for kube-system and the deployments' pods) less every runner manager, deploymentproxy and
`infra`'s (a protected runner's, counted whole here though they overflow too, #68), `kick`'s and `build-light`'s jobs at their full concurrent, by each job pod's default requests (job and
helper) in CPU and memory (1340m: `build-report`'s manager took 50m, #42, `build-light`'s manager and four jobs
450m, #51, `nightly`'s manager 50m, #46, and `manager`'s manager 50m, #60), plus the looper pool's room at its max
nodes less each node's daemonsets (#47: 2 x (1930m - 400m)), less `manager`'s 8 jobs (#60, in place of #53's reserve
of 4 x 250m): 2000m, 10 jobs of 200m, CPU the bound (25 once the looper pool's max is 4, #61). Its jobs fill the
normal nodes first; the ones that do not fit pend, which is what makes the cluster autoscaler add a looper node, and
it removes the node once its jobs end, back to 0; a job waits up to 15 minutes (`poll_timeout`) for its pod to start.
The render refuses runners the pool cannot hold. `control`'s defaults are a report's
(tacplus-dev/looper#165; 150m, the recap's p90 of 139m and ~8%, #53), the kind most of its jobs are; the managers
have `manager`'s slots (#60); any other job that raises its own is not counted. A larger pool, or a measured reserve, is a change to `gitlab-runner/pool.yaml`, and the count follows.

A job raises its own with GitLab's variables (`KUBERNETES_CPU_REQUEST`, `KUBERNETES_MEMORY_LIMIT` and the rest) up
to the ceiling; the helper container has its own small defaults. It may override nothing else: not its node
selector, tolerations, namespace, service account or pod annotations (the policy refuses any
`*_overwrite_allowed`). The runner managers (one Deployment per runner, in `ci`) run on the normal pool too, at the
PriorityClass `ci-runner-manager` (#39), above every job's pod (0, or the spot pool's classes and `control`'s, below) and preempting one when a manager has
no room: a manager that cannot schedule takes its whole runner down, as `kick`'s did while `control`'s old manager
still ran its jobs beside the new one's after an apply. A manager is counted in the pool's room, so it only takes back
its own; the job it evicts fails and is retried. A spot
node from 0 takes minutes, so a build job waits up to 15 minutes for its pod (`poll_timeout`); preemption is
handled the GitLab way, with `retry:` in the pipeline files (`runner_system_failure`, `stuck_or_timeout_failure`).

**A land's build first** (#42; tacplus-dev/looper#209). The looper starts every build but a manager's land as a report
build, on tacplus-dev/build's `BUILD_REPORT_TAGS`; their gates hold at most one node fewer than the spot pool has
(`BUILD_POOL_NODES`), and on `arm64, build-report` they run on `build-report`, whose jobs are `build`'s at the
PriorityClass `build-report`: value -1, below a land's build's jobs (`build`, below), `preemptionPolicy: Never`,
not the cluster's default. When the spot pool is full of report builds, the scheduler evicts one for a land's gates
pod at once instead of leaving it to wait for a report build to end (~55 minutes for tacplus's: on 2026-11-21 a
24-land candidate's first jobs got no pod for 16 minutes, the pool's 2 nodes held by four report builds, and the
manager gave up). The evicted job fails `runner_system_failure`, which tacplus-dev/build's CI file retries (twice).
The value stays at or above the cluster autoscaler's expendable cutoff (-10), so a pending report build still scales
the spot pool up. `ci/policy.sh` keeps the class's value in -10 to -1, never preempting, `build-report` its runner's
tag alone, and every other runner's jobs at no priority class but the spot pool's and `control`'s (below).

**The nightly between them** (#46; tacplus-dev/looper#220). On 2026-11-21/22 the nightly's security jobs (CodeQL,
on `build`'s tags) of 10 of 31 repositories waited Pending 15 minutes behind the report builds filling the spot
pool, failed `runner_system_failure` three times each, and published nothing. They cannot move to the normal pool: a
nightly's CodeQL asks 3500m / 12Gi (tacplus-dev/looper#189), and a normal node has 1930m / 6Gi to give. So the nightly
has a runner of its own on the spot pool, `nightly` (`arm64, build-nightly`; tacplus-dev/build's
`BUILD_NIGHTLY_TAGS`), whose jobs are `build`'s at the PriorityClass `build-nightly`: value 0, preempting. A land's
build's jobs run at the PriorityClass `build`: value 1, preempting. So on a full spot pool a land evicts a nightly or
a report build, and a nightly evicts a report build, never a land's; the evicted job fails `runner_system_failure` and
is retried. `build` is above 0 only on the spot pool, where no pod but the build jobs and the daemonsets runs, so
it evicts no deploymentproxy or deployment pod. The values cannot simply be shifted below 0 instead: a
PriorityClass's value cannot change once it exists, and `build-report`'s is -1. `nightly`'s `concurrent` is 4,
fixed, half the spot pool's room, so the nightly never takes the whole pool from the report builds. `ci/policy.sh`
keeps `build` above 0 and below the managers' class, `build-nightly` between `build-report`'s and `build`'s and at or
above -10, both preempting and neither the default, `build-nightly` the `nightly` runner's tag alone, and each
runner's jobs at its own class. The hub's decision on #46 (2026-11-26): interim, until the spot pool goes with the
merge train (tacplus-dev/cloud#114) and the nightly checks move with the release builds.

**The infra pipelines before the looper's reports** (#49). `control`'s jobs fill the normal pool first and only their
overflow scales the looper pool up (#47), so on 2026-11-23 tacplus-dev/cloud's pipelines 3100887560 and 3101379440
(`infra`, protected refs) had five jobs time out Pending (`0/8 nodes are available: 3 Insufficient cpu`) behind
report pods: `pool.yaml` counts `infra`'s and `kick`'s full concurrent, but the scheduler holds no room for them.
`control`'s jobs run at the PriorityClass `control-job`: value -1, below `infra`'s and `kick`'s jobs (0, theirs set
none; `build-light`'s too, #51) and below deploymentproxy's and the deployments' pods, `preemptionPolicy: Never`, not the cluster's default. When
the normal pool is full, the scheduler evicts a `control` job for an `infra` or `kick` job's pod at once; the evicted
job fails `runner_system_failure`, which the looper's CI files retry (twice: tacplus-dev/looper's
`ci/tacplus-dev.gitlab-ci.yml`, `.control`; `ci/instance.gitlab-ci.yml`), its pod Pending again until there is room. Below 0 rather than `infra` and `kick` above it: a class above 0
that preempts would evict deploymentproxy's or a deployment's pods (0) as readily as a report's. Its value stays at or
above the autoscaler's expendable cutoff (-10), so `control`'s overflow still scales the looper pool up; `ci/policy.sh`
keeps it so, never preempting, `control`'s jobs at it and no other runner's.

- **No privileged pod, no host path, no Docker socket.** Image builds use rootless BuildKit in the build job's own
  container (tacplus-dev/tacplus#315): every container of a build pod runs as uid 1000, and the build container
  alone is `Unconfined` for seccomp and AppArmor, as rootless BuildKit needs (GitLab's docs: "Set seccomp and
  AppArmor profiles"), with no capability added. Control and infra jobs run with seccomp `RuntimeDefault` and no
  privilege escalation. uid 1000 has no home in the job image, so every runner gives each job `HOME=/tmp/home`, an
  emptyDir (#20). Besides the policy on the render, the cluster itself refuses any pod in `ci` that is privileged, has
  a host path, the host's network, PID or IPC, a host port or an added capability (the admission policy
  `ci-pods`, run on an API server by `tests/admission_test.sh`), whoever creates it.
- **Namespace-scoped RBAC.** Each runner's service account holds a Role in `ci` only, with what the Kubernetes
  executor needs (pods, their exec, attach and logs, secrets, services, service accounts read, events read), every
  verb named. No ClusterRole, no ClusterRoleBinding.
- **No credentials for jobs.** Job pods run as `ci-job`, which has no role and no token in the pod. The
  NetworkPolicy `ci-no-metadata-server` keeps every pod in `ci` off the metadata server (169.254.169.254, and
  169.254.169.252 under Workload Identity), so no pod gets the node's service account or a workload identity. A job
  that needs Google Cloud federates its own GitLab id_token (WIF), as today.
- **The tokens.** Each runner's authentication token is a Secret Manager version named in its file
  (`tacplus.token`, `projects/<project>/secrets/<secret>/versions/<n>`, never "latest"), and on its pods as an
  annotation. At apply, `ci/runner-tokens.sh` reads that version as `cluster-admin-pipeline` and writes it into the
  Secret its pods mount (`gitlab-runner-<runner>` in `ci`); a new version restarts the runner. The token is never in
  this repository, in a GitLab variable or in the job's log.
- **The registration is the file's.** A runner's pods carry its tags (`tacplus.dev/runner-tags`) and whether it
  takes protected refs only (`tacplus.dev/runner-protected`, from `tacplus.protected`), so the render says what the
  hub registers in GitLab and the policy can hold it to the rules below.

`ci/policy.sh` checks all of it on the render (each runner's `config.toml` included): the pinned images, the
namespace-scoped RBAC, the absence of privileged pods, host paths and the Docker socket, that build pods land
only on the tainted spot pool and other jobs never, that only `control`'s and `infra`'s jobs tolerate the looper pool's taint,
and prefer the normal pool, and no other workload does, nor every taint (#47, #68), that no runner takes a VM runner's tag, and that the cloud,
cluster and deploy pipelines' tags are `infra`'s alone, which takes no other and is protected refs only;
`tests/policy_test.sh` breaks each rule and `tests/render_test.sh` checks the render.

**A bump** of the chart: its version, url and digest, the job image and our runner and helper images' release
(below) in `gitlab-runner/pin.yaml` together, then `gitlab-runner/fetch.sh` (which refuses an archive or an image
that is not the pinned digest, and a chart whose appVersion is not the images') and `UPDATE=1
tests/render_test.sh`; review the diff of `release/` and the fixture.

### Our GitLab Runner images

The runner manager's image and the jobs' helper image are built here (#21; the hub's decision on #21), not
upstream's: GitLab's 19.5.3 images, when #21 moved to our own, were built with go1.26.10 (GO-2026-6859) and git
2.54.0-r0, and no newer release existed. `ci/runner-images.sh` builds GitLab Runner's release at its commit (`gitlab-runner/pin.yaml`'s `build:`)
with go1.27.5 and at least x/net v0.64.0, klauspost/compress v1.20.2, go-jose v4.1.6 and saracen/fastzip v0.2.1 (a module the release
already requires newer, as 19.6.0's compress v1.20.3, stays), with upstream's ldflags, CGO off and `-trimpath`
(this repository's recipe: each binary is refused unless its SHA-256 is `build.runner_sha256` or
`build.helper_sha256`), and puts each binary on `alpine:3.24` (pinned by digest) with upstream's packages, files and config, from its base images'
Dockerfiles at the release's `RUNNER_IMAGES_VERSION` (`build.base_images`), without docker-machine (the
Kubernetes executor never runs it). There is no container runtime: Alpine's static `apk` installs the packages into
the root file system, unprivileged and without their scripts (the script does what those would: `/etc/gitconfig`'s
git-lfs filter, `/bin/bash` in `/etc/shells`, the certificates' links), each package checked against Alpine's signed
index, and `crane` assembles the image, one layer, on a registry of its own on localhost. linux/arm64 only, the
cluster's.

- **Reproducible.** Every file's time is the runner commit's, every owner root but the runner's home, the layer
  sorted: the image's digest is the build's identity. The build refuses an image whose digest is not the one
  `runner:` or `helper:` names, and a package whose version is not `build.packages`'.
- **Pushed once.** The `runner-images` job on main pushes an image to tacplus-dev/cloud's `ci-images` only when the
  registry does not have that digest, and only that digest; otherwise it pulls it. The cluster's nodes read the
  registry (`gke-nodes`); nothing else is pushed to it from here.
- **Checked in the gates.** `gates.yaml`'s full builds both images whenever their recipe (the script, or
  `pin.yaml`'s `build:`, `runner:` or `helper:`) differs from the main a land is on, so a new digest is proven on the
  build job's machine before it lands; the nightly scan builds them too.
- **The only GitLab Runner pin.** `build:` is ours alone: tacplus-dev/cloud#113 retired cloud's runner manager and
  its pins, so nothing there builds or runs GitLab Runner and `validate` no longer reads cloud (#65).
  `gitlab-runner/fetch.sh` (the `validate` job) refuses a `build:` whose version is not the chart's appVersion.

**A bump** (a new GitLab Runner release, a newer `alpine:3.24`, or a package Alpine has replaced: Alpine keeps only
each package's latest build, so the build stops being reproducible when one changes, and says which): change
`build:` (version, commit and branch; `base_images` to the release's `RUNNER_IMAGES_VERSION`; `alpine`; the
packages' versions), run `ci/runner-images.sh images` (it prints each binary's SHA-256 and each image's digest and
packages when they are not the pinned ones), put the new SHA-256s and digests in `pin.yaml`, run it again (it must
now pass), then `UPDATE=1 tests/render_test.sh`. The land's gates build it again, on another machine, and must
agree. Then remove the `security-exceptions.yaml` entries the `security` job lists as needed by no finding.

**Moving jobs over** is tacplus-dev/looper's (tacplus-dev/looper#84): a job moves here by switching its tags to
`arm64, control`, `arm64, kick` (the kicker and the plan, #36), `arm64, manager` (the managers, #60), `arm64, build`, `arm64, build-report` (report
builds, #42), `arm64, build-nightly` (the nightly, #46) or `arm64, build-light` (build's pending, plan and reports, #51), these runners' own; no in-cluster
runner holds a VM runner's tag (`autoscale`, `autoscale-16`, `gce`; `ci/policy.sh` refuses one), so a job still
tagged for the VMs never lands here (#13). The
GitLab runners' tags follow `tacplus.tags` (the hub's step 7); `control` stays paused until tacplus-dev/looper#84
gives its pod what the looper's jobs need. The spot pool's size waits on tacplus-dev/cloud#7; this uses whatever
pool exists. The three infrastructure pipelines keep their tags and move by the hub's switch-over to `infra`
(below).

### The infra runner

tacplus-dev/cloud#11 removed every standalone runner VM (Jody: the only VMs are Kubernetes nodes), and
tacplus-dev/cloud#113 the `cluster` and `deploy` pools and their manager: they are gone. Three pipelines ran on those
VMs with no in-cluster runner to move to: tacplus-dev/cloud's (tag `cloud`), this one (`cluster`) and
fleet-seatrials' deploy (`deploy`). They hold the most powerful credentials we have (WIF to the projects, and
cluster-admin on `dev`), so they share no runner with the agents' `control` jobs or the builds, as the VM pools kept
them apart (the hub's decision under Jody's act-on-recommendations rule, 2026-11-16; #25). `infra`
(`gitlab-runner/runners/infra.yaml`) is that runner, like `control` on the normal pool, with:

- **its three tags and no other.** `ci/policy.sh` refuses any other runner holding `cloud`, `cluster` or `deploy`,
  and `infra` holding any other tag: no agent's or build's job ever runs beside those credentials, and no
  infrastructure job runs on a runner that takes agents' jobs.
- **protected refs only** (`tacplus.protected: true`; GitLab's `ref_protected` at its registration, tacplus-dev/cloud's
  `gitlab` stack's, cloud#64): a
  merge request's or a branch's pipeline gets no runner from it, as Workload Identity Federation admits only the
  protected refs anyway. The policy refuses an `infra` that is not.
- **no credential in the pod:** no service account token, and no Google account (the `ci` NetworkPolicy keeps every
  pod off the metadata server); each job federates its own GitLab `id_token` through WIF, as it did on the VMs.
- **its token** the Secret Manager version `gitlab-runner-infra` (version 1), which tacplus-dev/cloud's `dev` stack
  makes beside `gitlab-runner-build` and `gitlab-runner-control`, readable by `cluster-admin-pipeline` only. Cloud's
  `gitlab` stack registers the runner (paused) and writes that version itself, as it kept the VM runners' tokens
  (cloud#64, the hub's scope): nothing else registers it, and the token never leaves that pipeline.

**The switch-over** is done (tacplus-dev/cloud#66): in one step the hub unpaused `infra` and paused the VM runners
that carried `cloud`, `cluster` and `deploy` (tacplus-dev/cloud's `cluster` and `deploy` pools), by a commit to
tacplus-dev/cloud's `gitlab` stack (`infra`'s `paused = false`), not a change in GitLab's settings, which that stack's
next apply would revert (cloud#64); one cloud and one cluster pipeline then ran green on `infra`, and
tacplus-dev/cloud#113 deleted those pools. A new tag or a new pipeline on `infra` is a pull request here (its file and
the policy), not a registration change.

**Risk recorded:** this pipeline then runs inside the cluster it manages, and tacplus-dev/cloud's inside the cluster
it makes. If the cluster is lost, neither has a runner to rebuild it with. The way back is a GitLab-hosted arm64 runner
enabled on tacplus-dev/cloud for the rebuild (a spend Jody approves then): its pipeline makes the cluster again,
this one's `infra` comes back with the cluster's `ci` namespace, and the hosted runner is turned off again.

## Security checks

tacplus-dev/looper#49's deterministic floor, as a job of this pipeline (tacplus-dev/build's checks never reach it:
this pipeline has its own GitLab project and identity), for the pipeline that holds cluster-admin. The `security`
job (`ci/security.sh`) runs in every pipeline, so on every push and merge request, and nightly on the schedule:

| Tool | On |
|---|---|
| OSV-Scanner | the tree's dependency manifests and lock files (none today: shell and YAML) |
| `govulncheck -mode=binary` | every pinned tool binary the pipeline runs, `bin/`: yq, kubeconform, helm, crane, kubectl, gke-gcloud-auth-plugin, gitleaks, kube-apiserver, etcd, osv-scanner, govulncheck, trivy |
| gitleaks | the tree, and every commit of its history (the job fetches it whole) |
| Trivy | the CI image the jobs run in (`CI_JOB_IMAGE`, `ghcr.io/tacplus-dev/tacplus/build:2.6`), for the runner's platform; and each image the commit deploys, by the digest its pin names, for linux/arm64 (the cluster's): `gitlab-runner/pin.yaml`'s `runner`, `helper` and `job`, `deploymentproxy/pin.yaml`'s `image` (#9); our runner and helper images from the `runner-images` job's OCI layouts (`SECURITY_IMAGES`), each its pinned digest, so this job needs no credential for the private registry (#21) |
| Trivy's config checks | the render the tree holds, `tests/fixtures/render/out/` (what we deploy, as `render.sh` writes it), never the vendored releases `gitlab-runner/release/` and `deploymentproxy/release/`, upstream's files with upstream's defaults (#33: scan what ships); a tree with no render fails |

The tools are pinned in `ci/tools.sh`, each by its version and a SHA-256: the Go ones built at their module's
version with a pinned Go toolchain, the module checked against its go.sum hash (h1:, a SHA-256) and the checksum
database, and with the fixed release of any dependency an advisory names that the tool's own release does not have
yet (gitleaks and OSV-Scanner, #10: instead of an exception); kubectl, gke-gcloud-auth-plugin and Trivy downloaded from their releases and checked against the
SHA-256 of the file for linux/amd64 or linux/arm64. The vulnerability databases are each tool's of the day.

**The policy**, looper-scan's: it fails only on what ships (tacplus-dev/looper#225; tacplus-dev/roadmap
`decisions/security-gates-ship-only-2026-11-23.md`; #55). Every finding has a `scope`, from the scan that made it:
`shipped`, OSV-Scanner's, gitleaks' and Trivy's on each image the commit deploys (those run in the cluster, so they
ship: `job:` too, though it is the CI image), and Trivy's config checks on the render; `tooling`, govulncheck's on `bin/` and Trivy's on the CI image, which
only the pipeline runs. A finding in CI tooling is **reported, never failing**: the summary counts and lists those the
policy would fail if they shipped, under "CI tooling (reported, never failing)". In what ships, the job fails on any
secret, and on any HIGH or CRITICAL finding with a fixed version, unless an unexpired entry of
`security-exceptions.yaml` accepts it (by its id or an alias, a CVE or GHSA); a govulncheck finding (a vulnerable
symbol in the binary) counts HIGH, govulncheck giving no severity. An exception accepts a finding of either scope. A
tool that cannot run fails it, and so does an exception that has expired or says less than its four fields, whatever
it accepts:

```yaml
exceptions:
  - id: GO-2026-6860            # the finding's id, or an alias
    reason: "why it is accepted, and what fixes it"
    decided_by: Jody Scott
    expires: 2026-12-04         # YYYY-MM-DD; the job fails from the day after
    where: kubectl              # where it accepts it: a path or a path glob (* and ? within a path segment, ** across)
```

Exactly those fields, which looper-scan reads too, `where` optional (tacplus-dev/looper#182): matched against the
finding's `where` without its line number, or the place in its parentheses (a binary's name, an image), as
looper-scan matches it; an entry without one accepts its id in every file, and the summary warns of it (every entry
here has one, #45; an empty one fails). The summary lists the entries no finding needs any more, to
remove (but not those of Trivy's config checks, `KSV-`: looper-scan's nightly runs them on the whole tree, the vendored
releases too, and this job on the render only; #30, #33). Trivy's KSV-0053 (exec into pods) and KSV-0056 (manage networking) are
accepted for the RBAC this repository grants by design (#28): the runners' `gitlab-runner-*` (`pods/exec`,
`pods/attach`, `services`), each deployment's `fleet-deploy` and `deployment-operator` (`services`, `endpoints`, `networkpolicies`) and
deploymentproxy's ClusterRole (`networkpolicies`, delete only), each entry in its own file only: the render's
fixture and the vendored ClusterRole (#45). A grant of them in any other file fails the nightly. **The report:** the job's artifact `src/security/`, kept 30 days, pass or fail: `findings.json` (every
finding: tool, scope, id, aliases, severity, fix, where, and whether an exception accepts it or it fails the job),
`summary.md` (also in the job's log), `verdict`, and `raw/`, each tool's own JSON. `tests/security_test.sh` tests the
job: a planted secret, in the tree or the history only, fails it, and so does a planted vulnerable lockfile pin or
deployed image; the same finding in a tool binary or the CI image passes, listed as CI tooling; an expired exception
fails it; a clean tree passes.

## Never

- Deploys a fleet's workloads.
- Touches letsencrypt's certificates, or restarts it.
- Holds tenant data.
- Deletes a deployment namespace when an entry is removed. That is a separate manual job, Jody's, named as such, in
  a deletion pipeline only.

Work arrives as issues; see github.com/tacplus-dev/looper.
