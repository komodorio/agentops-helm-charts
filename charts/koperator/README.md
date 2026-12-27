# koperator

Koperator deploys and scales AgentOps agents in the namespaces you choose. It runs in your cluster
and only dials out to the AgentOps control plane. Nothing dials in.

You install it once, with one Helm command, for a list of namespaces or for the whole cluster (see
[Namespace modes](#namespace-modes)). In namespaces mode, its write access is limited to those
namespaces.

## Install

1. Create the namespaces koperator will manage, or set `createNamespaces=true` to let koperator
   create them (see [Namespace creation](#namespace-creation)). By default, koperator never creates a
   namespace.
2. Create a Secret with the install key. AgentOps shows the key once, when you create the deploy
   target.

   ```bash
   kubectl create namespace agentops
   kubectl -n agentops create secret generic koperator-credential --from-literal=key='<install key>'
   ```

3. Install the chart:

   ```bash
   helm upgrade --install koperator oci://ghcr.io/komodorio/charts/koperator \
     --namespace agentops \
     --set controlPlane.url=https://kaop.komodor.com \
     --set credential.existingSecret=koperator-credential \
     --set 'namespaces={team-a,team-b}'
   ```

AgentOps calls each install a management cluster in the UI. The API and the chart values still call it a deploy target.

AgentOps generates these commands for each management cluster, with the release name `koperator-<management
cluster name>`. The management cluster page (its Workloads section) shows them again under **Install / upgrade**, with a placeholder
for the key. To upgrade koperator to a new chart version, run the `helm` command again.

The chart never takes the install key as a value. A value on the command line goes into the shell
history, into CI logs and into the stored Helm release.

## Values

The keys from `controlPlane` to `leaderElection` are koperator's own config. The
chart writes them into a ConfigMap and gives it to koperator with `--config`.
`values.schema.json` is generated from the same schema, so Helm refuses a wrong value at install
time. Do not edit it by hand.

| Value | Default | Description |
|---|---|---|
| `enabled` | `true` | Read only by a parent chart's `condition:`, such as the AgentOps on-prem umbrella. Ignored otherwise. |
| `namespacesCreatedByParent` | `false` | Set by a parent chart that creates `namespaces` in a hook that runs before koperator's own hooks, such as the AgentOps on-prem umbrella. Skips the install-time check that each one already exists. |
| `serviceAccount.annotations` | `{}` | Annotations of koperator's own ServiceAccount, for example the IRSA role it reads agent image digests from ECR with. See [Image digests and registry credentials](#image-digests-and-registry-credentials). |
| `imagePullSecrets`, `nodeSelector`, `tolerations` | empty | For koperator's own pods and hooks. Empty falls back to a parent chart's `global.imagePullSecrets`, `global.nodeSelector` and `global.tolerations`. |
| `controlPlane.url` | — | Required. HTTPS only, unless `controlPlane.allowInClusterHttp`. Rendered as a template, so a parent chart can name its release namespace. |
| `controlPlane.allowInClusterHttp` | `false` | Allows `http://` to an AgentOps Service in this cluster, named `<service>.<namespace>.svc` or `<service>.<namespace>.svc.cluster.local`, for koperator installed beside AgentOps. The install key then travels unencrypted on the pod network; no proxy is used for that call. |
| `credential.existingSecret`, `credential.key` | —, `key` | Required. The Secret with the install key, in the release namespace. It is mounted as a file. |
| `namespaces` | `[]` | Required with the workloads module. The namespaces koperator manages, each of which must exist unless `createNamespaces`, or `["*"]` for every namespace that is not denied. See [Namespace modes](#namespace-modes). With the workloads module off, the namespaces where the autoscaling module scales Deployments. See [Scaling only](#scaling-only). |
| `deniedNamespaces` | `[]` | Namespaces koperator never manages, in both modes. `kube-system`, `kube-public`, `kube-node-lease` and the release namespace are always denied. |
| `createNamespaces` | `false` | Lets koperator create a namespace it may manage and that does not exist. It gives koperator `create` on Namespaces. Only with the workloads module. See [Namespace creation](#namespace-creation). |
| `clusterClaim.namespace` | `kube-system` | Where a cluster-wide koperator keeps its claim. Every koperator in a cluster must use the same value. |
| `guardrails.*` | no limits | `maxCpu`, `maxMemory`, `maxReplicas`, `runBehaviours`, `registries`, `allowedFields`. Koperator refuses a spec outside them. See [Deploy limitations and the spec allowlist](#deploy-limitations-and-the-spec-allowlist). |
| `uninstall.policy` | `keep` | What `helm uninstall` does to the agents: `keep`, `scale_to_zero` or `delete`. See [Uninstall](#uninstall). |
| `discovery.reportInlineSecrets` | `false` | `true` sends to AgentOps the inline secrets of the agents installed with Helm. See [Agents installed with Helm](#agents-installed-with-helm). |
| `proxy` | — | Koperator's proxy config: HTTP(S) proxy for calls to the control plane and for the agent image digest lookups. |
| `proxyEnv.httpsProxy`, `proxyEnv.httpProxy`, `proxyEnv.noProxy` | — | The container's `HTTPS_PROXY`, `HTTP_PROXY` and `NO_PROXY`, set independently of `proxy`. |
| `proxyEnv.existingSecret` | — | A Secret with the keys `HTTPS_PROXY` (required) and `HTTP_PROXY` (optional), in place of `proxyEnv.httpsProxy` and `proxyEnv.httpProxy`, for a proxy URL that holds a password. |
| `agentEgress.proxy`, `agentEgress.caBundle` | `false`, `false` | Give every agent koperator's proxy, and the CAs of `caBundle`, in a Secret and a ConfigMap koperator owns per agent. They replace the agent spec's own. See [Proxy and internal CA](#proxy-and-internal-ca). |
| `caBundle.existingConfigMap`, `caBundle.key` | —, `ca.crt` | Extra CAs for the control plane, the proxy and the registries agent images are pulled from (koperator reads each image's digest from its registry). |
| `agentChart.existingConfigMap`, `agentChart.key` | —, `chart.tgz` | Your own version or fork of the agent-base chart, packaged as a `.tgz`. Koperator renders agents from it instead of its built-in chart. |
| `registry` | — | A mirror for agent images. |
| `logLevel` | `info` | Koperator's own log level, outside its modules. AgentOps may change it and each module's `logLevel`, live, and may turn on debug for up to 24 hours. |
| `modules.{config,workloads,autoscaling}.{enabled,logLevel}` | all on | Which modules run. The config module also needs a grant from AgentOps. The chart gives each module that is on only the permissions it uses (see [Permissions](#permissions)). The autoscaling module alone is a [scaling-only install](#scaling-only). |
| `modules.harbor.{enabled,logLevel}`, `modules.harbor.adapterImage`, `modules.harbor.adapterImages` | off; `<image.registry>/kaop-harbor-adapter:latest`; `[<image.registry>/kaop-harbor-adapter]` | The harbor module runs the Harbor benchmark passes handed over to this cluster, one adapter Job for each pass. It also needs a grant from AgentOps. `adapterImage` is the adapter image of a pass whose pass target names none. A pass whose adapter image comes from a repository that `adapterImages` does not list ends `abandoned`. See [Permissions](#permissions). |
| `modules.config.{namespace,rotationKey,resyncInterval,ownershipCheckInterval,listCacheTTL,resyncJitter}` | release namespace, `5m` | The config module's settings. See [The config module](#the-config-module). |
| `configModule.crds.install` | `true` | With the config module on, install and upgrade the `agentops.komodor.io` CRDs. The chart skips a CRD that another release owns. |
| `configModule.rotationKey.create` | `true` | With the config module on, a hook Job creates the rotation-key Secret when it does not exist. It never changes the Secret. |
| `leaderElection.*` | koperator defaults | The lease is in the release namespace by default. It has the release's full name, so two koperators in one namespace do not share it. |
| `telemetry.enabled`, `telemetry.otlpEndpoint` | `true`, — | Koperator's own metrics and traces, and the OTLP/HTTP collector to send them to. |
| `forceClaim` | `[]` | Claims to take over from another koperator: namespaces, or `"*"` for the cluster claim. See below. |
| `autoscaler.mode` | `auto` | What scales the `scale_to_zero` agents. `auto`: the mode AgentOps sends, `keda` when it sends none. An agent koperator scaled waits with koperator's autoscaler until KEDA is usable. `keda`: a KEDA ScaledObject for each agent. `native`: koperator scales each agent from its queue depth, and renders no KEDA object; `scale_to_zero` then needs no KEDA. On the switch, koperator takes each agent from KEDA with no pod restart: it keeps the replica count, then deletes the ScaledObject and TriggerAuthentication it applied, or that the Helm release it adopted installed. It leaves any other ScaledObject alone. Afterwards KEDA is no longer needed: set `keda.enabled=false`, or uninstall your own KEDA. The chart refuses `native` when the workloads module is on and the autoscaling module is off: then nothing scales the `scale_to_zero` agents. |
| `keda.enabled` | `false` | Deprecated: with `autoscaler.mode: native`, koperator needs no KEDA. Install KEDA with this chart. See below. |
| `replicaCount` | `2` | Koperator replicas. Two give high availability. Set `1` to halve the footprint. See [High availability](#high-availability). |
| `topologySpreadConstraints` | `[]` | Replaces the soft spread across nodes that the chart sets when `replicaCount` is more than 1. |

## One install per release

The Helm release name identifies the install in the cluster. AgentOps names it `koperator-<management
cluster name>`, and a name is unique in an account, so each management cluster has its own release. The
chart still accepts `installId` from an older install command, and ignores it.

## Namespace modes

| Mode | `namespaces` | Koperator manages | RBAC |
|---|---|---|---|
| Namespaces (default) | `[team-a, team-b]` | The listed namespaces only. Adding one is a `helm upgrade`. | A `Role` in each listed namespace. |
| Cluster-wide | `["*"]` | Every namespace that is not denied, including namespaces created later. | One `ClusterRole` (see [Permissions](#permissions)). |

```bash
helm upgrade --install koperator oci://ghcr.io/komodorio/charts/koperator \
  --namespace agentops \
  --set controlPlane.url=https://kaop.komodor.com \
  --set credential.existingSecret=koperator-credential \
  --set-json 'namespaces=["*"]' \
  --set-json 'deniedNamespaces=["payments","monitoring"]'
```

In both modes, koperator never manages `kube-system`, `kube-public`, `kube-node-lease`, its release
namespace, or a namespace in `deniedNamespaces`. It refuses an agent there with `guardrail_refused`,
and it does not watch or change any agent object there. It reports the deny list to AgentOps, which
refuses a deploy there before it reaches the cluster. In namespaces mode, the chart fails if a listed
namespace is denied. To change the mode or the deny list, run `helm upgrade` with the new values.

Choose cluster-wide mode only for a cluster that one team owns:

- Kubernetes RBAC cannot grant "every namespace except these". In cluster-wide mode, koperator's
  ServiceAccount can read and write Secrets in every namespace, `kube-system` included. Only
  koperator's code keeps it out of the denied namespaces.
- A cluster-wide koperator must be the only koperator in the cluster, from any AgentOps account.

### Namespace creation

By default, koperator never creates a namespace. In namespaces mode, the chart fails if a listed
namespace does not exist. In cluster-wide mode, koperator refuses an agent in a namespace that does
not exist, with `guardrail_refused`.

With `createNamespaces=true`:

| Mode | What creates the namespace | When |
|---|---|---|
| Namespaces | A pre-install and pre-upgrade hook Job, with the koperator image (`koperator create-namespaces`). | Before the chart puts its Roles in the listed namespaces. |
| Cluster-wide | Koperator. | When AgentOps deploys an agent to a namespace that is not denied and does not exist. A Stop or a delete never creates one. |

- Koperator never creates a denied namespace, in either mode.
- Koperator never deletes a namespace, also one that it created. `helm uninstall` keeps it.
- A namespace that koperator creates has the annotation
  `kaop.komodor.com/created-by-koperator: <release namespace>/<release name>`.
- Kubernetes RBAC cannot limit `create` to names. In namespaces mode, the hook's ServiceAccount gets
  `create` on Namespaces, and the chart deletes it when the hook ends. In cluster-wide mode, koperator's
  ClusterRole gets `create` on Namespaces. Only koperator's code limits which namespaces it creates.
- Koperator reports the value to AgentOps as `capabilities.create_namespaces`.

## One koperator per namespace

Before it installs or upgrades anything, the chart claims each managed namespace. The claim is a
`Lease` named `koperator-claim` in that namespace. Its holder is the Helm release, as
`<release namespace>/<release name>`.

- If another koperator holds a namespace, the install fails and names that koperator:

  ```text
  namespace "team-b" is already managed by koperator release "agentops/koperator".
  Uninstall that koperator, or add the namespace to forceClaim to take it over: --set 'forceClaim={team-b}'
  ```

- Installs from different AgentOps accounts can share a cluster if their namespaces do not overlap,
  in namespaces mode.
- If a koperator was deleted without `helm uninstall`, its claims stay. Take a namespace over with
  `--set 'forceClaim={team-b}'`. The Lease then records the previous holder in the annotation
  `kaop.komodor.com/previous-holder`.
- When an upgrade removes a namespace from `namespaces`, the chart releases its claim.
- `helm uninstall` releases the claims after it applies the uninstall policy (see
  [Uninstall](#uninstall)).

A cluster-wide install holds one claim for the whole cluster instead: a `Lease` named
`koperator-cluster-claim` in `clusterClaim.namespace` (`kube-system` by default).

- A cluster-wide install fails while another koperator holds any namespace claim, or the cluster
  claim. A namespaces-mode install fails while another koperator holds the cluster claim. Each
  message names the holder.
- Each install writes its own claim first, then checks for the other kind, and undoes its writes on
  a conflict. So two installs that run at the same time cannot both pass.
- Take a stale cluster claim over with `--set 'forceClaim={*}'`. In cluster-wide mode, `forceClaim`
  can name any namespace, and the hook deletes that namespace's stale claim.
- An upgrade that changes the mode releases the claims of the old mode.
- A running cluster-wide koperator also refuses a namespace that another koperator claims, and its
  workloads module fails with `cluster_claim_lost` if another koperator takes the cluster claim. This
  holds when a GitOps tool skips the hook.

A pre-install and pre-upgrade hook Job (`<release>-claim`) does the claim. It checks every namespace
before it writes any. If a write still fails, it undoes the claims it wrote in that run. If it fails,
its log tells you why: `kubectl -n <release namespace> logs job/<release>-claim`.

## The config module

The config module reconciles the AgentOps custom resources (`HostedAgent`, `KnowledgeBase`,
`Guardrail` and the other `agentops.komodor.io` kinds) through the AgentOps API. It is on by default.
It runs only when both are true:

- `modules.config.enabled` is `true`, which is the default;
- AgentOps grants the `config` module to the install. Until then, the module does nothing.

The install commands that AgentOps shows set `modules.config.enabled` explicitly: `true` when the
management cluster's key holds the config module. For a cluster that holds only configuration, also set
`modules.workloads.enabled=false`. Then `namespaces` is not required:

```bash
helm upgrade --install koperator oci://ghcr.io/komodorio/charts/koperator \
  --namespace agentops --set controlPlane.url=<url> --set credential.existingSecret=<secret> \
  --set modules.workloads.enabled=false
```

With the module on, the chart installs 21 cluster-scoped CRDs, so the user who installs it must be
allowed to create CRDs. Set `modules.config.enabled=false` when you cannot, or when the install must not
run the module.

The module reads custom resources in one namespace: `modules.config.namespace`, or the release
namespace when it is empty. Koperator never creates that namespace: create it before you install.
The install stops if it does not exist (except under GitOps, see below). The chart creates a `Role`
and a `RoleBinding` there. They allow:

- `get`, `list`, `watch`, `update`, `patch` on each `agentops.komodor.io` kind. There is no
  `create` and no `delete`: the module writes only the finalizer and the status of a resource
  that a person declared.
- `get`, `update`, `patch` on the status of each kind.
- `get` on Secrets, by name. The module reads the Secrets that a resource references and the
  rotation key. It never lists Secrets.

The module gets no cluster-wide permission.

The chart installs the CRDs as ordinary templates, so `helm upgrade` updates their schema. Each CRD
has `helm.sh/resource-policy: keep`: `helm uninstall` does not delete the CRDs or your custom
resources. The CRDs are cluster-scoped, so one release owns them. When a CRD exists and another Helm
release or `kubectl` put it there, the chart skips it, and the install notes name the owner. The CRD
then keeps the schema of the owner's chart version. Set `configModule.crds.install=false` when another
process installs them.

When you uninstall the release that owns the CRDs, they stay at its version. To let another release
upgrade them, give that release their ownership:

```bash
for crd in $(kubectl get crd -o name | grep agentops.komodor.io); do
  kubectl annotate --overwrite "$crd" meta.helm.sh/release-name=<release> meta.helm.sh/release-namespace=<namespace>
done
```

Run the module in one release for each namespace. Two releases with the module on in the same
namespace, both granted `config`, reconcile the same custom resources. The install notes warn when
another installed release has the module on in the module's namespace (it has a `-config-module` Role
there). Then set `modules.config.enabled=false` in one of them.

The rotation key is an HMAC key. The module uses it to see when a referenced Secret changes, and it
writes the result to the status of the resource. A new key sends each secret value to AgentOps again,
once. So the chart does not render the Secret `modules.config.rotationKey.name`. A pre-install and
pre-upgrade hook Job (`koperator ensure-rotation-key`) creates it with a random key when it does not
exist, and never changes it. This works the same under [GitOps](#gitops-argo-cd-flux-helm-template),
and two releases in one namespace share the key. The Secret has the annotation
`kaop.komodor.com/created-by-koperator: <release namespace>/<release name>`. A Secret from an earlier
version keeps it under `agentops.komodor.io/`. `helm uninstall` keeps the Secret. The hook's ServiceAccount gets `create` on Secrets in the module's namespace, because RBAC cannot
limit `create` to names, and `get` on the rotation key only. The chart deletes it when the hook ends.
Set `configModule.rotationKey.create=false` when you create the Secret yourself.

## Scaling only

With the workloads module off and the autoscaling module on, koperator deploys nothing. It scales
only the Deployments in `namespaces` that opt in with two labels:

```bash
kubectl -n <namespace> label deployment <name> \
  kaop.komodor.com/autoscale=true kaop.komodor.com/agent-id=<agent id>
```

Koperator also reads the two labels with the prefixes `agentops.komodor.io/` and `agentops.komodor.com/`.
Only `autoscale=true` opts a Deployment in: an `agent-id` label alone does not. If two prefixes give
different values, koperator does not scale the Deployment, and it records a Warning Event on it.

Use it when another tool deploys your agents, for example Argo CD, Flux or Helm. Install it:

```bash
helm upgrade --install koperator-scaling oci://ghcr.io/komodorio/charts/koperator \
  --namespace agentops-scaling \
  --set controlPlane.url=https://kaop.komodor.com \
  --set credential.existingSecret=koperator-credential \
  --set modules.workloads.enabled=false --set modules.config.enabled=false \
  --set-json 'namespaces=["team-a"]'
```

Koperator always scales an opted-in Deployment itself, whatever `autoscaler.mode` is, so a
scaling-only install needs no KEDA. It has no claim hook, no namespace hook and no uninstall hook. It
claims no namespace, so it can run beside a workloads install, also a cluster-wide one, in the same
namespaces.
One scaler for each agent is a rule in AgentOps, not a claim in the cluster. `helm uninstall` leaves
each replica count as it is.

Do not turn the workloads module off with `helm upgrade` on a release that has it on. The upgrade does
not run the claim hook, so the release keeps its namespace claims, and no other koperator can claim
those namespaces without `forceClaim`. Uninstall the release, then install it again as scaling only.

In each namespace, or in one `ClusterRole` with `namespaces: ["*"]`, the chart allows only:

- `get`, `list`, `watch` and `patch` on Deployments. `patch` writes the `autoscaler-state`
  annotation. RBAC cannot limit `patch` to one annotation.
- `get` and `update` on `deployments/scale`.
- `list` and `watch` on HorizontalPodAutoscalers and KEDA ScaledObjects. Koperator does not scale a
  Deployment that another scaler targets.
- `create` and `patch` on Events. Koperator records an Event on a Deployment whose opt-in labels
  conflict.

It also gets the leader election Role in the release namespace and the read-only, name-limited
cluster-wide permissions below. It gets no access to Secrets, ConfigMaps, Services, ServiceAccounts,
Pods or Leases in the scaled namespaces, and cannot create or delete an object other than an Event.

## Permissions

In namespaces mode, in each managed namespace, the chart creates a `Role` and a `RoleBinding`.
With the workloads module on, they allow:

- Write: Deployments, Services, ConfigMaps, Secrets (including Helm release Secrets, for adoption),
  ServiceAccounts, KEDA ScaledObjects and TriggerAuthentications, Leases.
- Create: Events.
- Read: ReplicaSets, ResourceQuotas, Pods, Events, and `pods/log`. The status pass uses them to
  report rollout progress, failure reasons and quota headroom. Koperator sends at most 4 KiB of a
  failed container's log, and it removes secrets from the log before it sends it.

With the autoscaling module on, they also allow:

- Write: `get` and `update` on `deployments/scale`. Koperator sets each agent's replica count through it.
- Read: `list` and `watch` on HorizontalPodAutoscalers. Koperator does not scale a Deployment that
  another scaler targets.

With the workloads module off, the autoscaling module gets only the rules in
[Scaling only](#scaling-only).

With the harbor module on, they also allow:

- Write: `get`, `list`, `watch`, `create`, `patch` and `delete` on Jobs. Koperator creates one adapter
  Job for each Harbor pass, suspended, writes the pass's worker token into a Secret that the Job owns,
  then starts the Job with `patch`. It deletes the Job when the pass ends.
- With the workloads module off: Secrets (the token Secret), and `get` and `list` on Pods and `list` on
  Events, to report why an adapter Job cannot start.

The harbor module also gets, in each managed namespace, the ServiceAccount `kaop-harbor-adapter`, with a
Role that allows `create`, `get`, `list`, `watch` and `delete` on Pods, `create` and `get` on `pods/exec`
(an exec over a websocket needs both), and `get` on `pods/log`. The adapter Job runs as it, and starts one pod for each trial. Koperator itself gets no
right to exec into a pod or to create a Role. The adapter can reach every pod in its namespace, so bind
an agent's pass target to a namespace that is used for benchmarks only. The harbor module needs
`namespaces` listed: the chart refuses it in cluster-wide mode.

In cluster-wide mode, the chart creates one `ClusterRole` and `ClusterRoleBinding` instead, with the
same access in every namespace, except that it does not allow Lease writes, which koperator does not
use there. It adds read access to Leases (to see the claims of other koperators)
and `get` on Namespaces (to refuse an agent in a namespace that does not exist). With
`createNamespaces`, it also allows `create` on Namespaces (see [Namespace creation](#namespace-creation)).

In the release namespace, the chart creates a Role for the leader election Lease and Events.

The only cluster-wide permissions are read-only and limited by name: the KEDA CRDs
`scaledobjects.keda.sh` and `triggerauthentications.keda.sh`, and the `kube-system` namespace.

The claim hook and the uninstall hook run only with the workloads module on.
The claim hook has its own ServiceAccount and Roles. They allow Leases only, and the chart deletes
them when the hook ends. In `clusterClaim.namespace`, its Role reaches only the
`koperator-cluster-claim` Lease (and creates it, for a cluster-wide install). A cluster-wide install's
hook also lists Leases in the cluster and deletes stale `koperator-claim` Leases.
On an upgrade, the hook runs as koperator's own ServiceAccount, whose Roles still reach the namespaces
the upgrade removes. If that account does not exist yet, the hook uses its own, as an install does. That
happens when a parent chart's upgrade (the on-prem umbrella) installs koperator for the first time.

The uninstall hook has its own ServiceAccount. The chart binds it to koperator's Roles, or to
koperator's `ClusterRole` in cluster-wide mode, so the hook has koperator's access to the agents. It
also gets a Role in the release namespace to get and scale the koperator Deployment and to list its
pods. In cluster-wide mode it also gets a Role to delete the `koperator-cluster-claim` Lease, and a
`ClusterRole` to delete this install's `koperator-claim` Leases. The chart deletes all of them when
the hook ends.

Kubernetes RBAC cannot give "metadata only" access: reading the metadata of a Secret needs the same
`get`, `list` and `watch` verbs as reading its value. So the code holds this rule, not RBAC.
Koperator watches Secrets and ServiceAccounts as metadata only. It reads the value of a Secret that
it did not create only in one case: a pull Secret in the agent's `imagePullSecrets` that the
reference rules allow. Koperator uses it only to find the image digest (see
[How koperator applies an agent](#how-koperator-applies-an-agent)). The kubelet uses the same Secret
to pull the image. A test in the workloads module fails if the module code reads a Secret value.

## Deploy limitations and the spec allowlist

Koperator checks each agent spec from AgentOps before it applies the spec. If one check fails,
koperator refuses the whole spec with `guardrail_refused`. The message names each field and rule.
Koperator applies no part of a refused spec, and the agent keeps its last applied state. AgentOps
cannot change the deploy limitations, because they are in your chart values. The UI calls them
Deploy Limitations; the values key stays `guardrails`.

| Value | What koperator refuses |
|---|---|
| `namespaces`, `deniedNamespaces` | An agent in a namespace that is not in the list, or that is denied. In cluster-wide mode, an agent in a namespace that does not exist, or that another koperator claims. |
| `guardrails.maxCpu`, `guardrails.maxMemory` | A pod whose CPU or memory requests or limits are more than the ceiling. When you set a ceiling, a container without a limit is refused too. The chart defaults count. |
| `guardrails.maxReplicas` | `replicaCount`, or a KEDA `minReplicaCount` or `maxReplicaCount`, that is more than the ceiling. |
| `guardrails.runBehaviours` | A run behaviour that is not in the list. Empty allows all. |
| `guardrails.registries` | An image whose registry host and path do not start with an entry, for example `ghcr.io/acme`. A name without a host is on `docker.io`. Empty allows all. |
| `guardrails.allowedFields` | A spec field that is not in the list. Empty allows the whole allowlist below. The list can only make the allowlist smaller. |

The spec is the values of the agent-base chart. Koperator copies only the allowed fields into the
values it renders, and refuses a spec with any other field.

| Fields | Rule |
|---|---|
| `image`, `imagePullSecrets`, `replicaCount`, `autoscaling`, `resources`, `nodeSelector`, `tolerations`, `affinity`, `podAnnotations`, `env`, `serviceAccount.name` | Allowed. |
| `agent.*` except `agent.agentId`, `llm.disabled`, `llm.mode`, `llm.credentialRef`, `clusterName`, `preStopDrainSeconds`, `runDrainSeconds`, `shutdownExitMarginSeconds` | Allowed (agent config and skills). |
| `shadow.{enabled,deployKind,unguardedEgressAccepted,declaredReadOnly}` (`declaredReadOnly` is the name before the rename; either one turns the proxy off) | Allowed. AgentOps sets them on a shadow revision; the rest of `shadow.*` (proxy, secrets) is koperator's and is refused in a spec. |
| `controlplane.workerToken.{existingSecret,key}`, `llm.anthropicApiKey.{existingSecret,key}` | Allowed. The Secret must be usable (see below). When AgentOps delivers the worker token, koperator replaces `controlplane.workerToken` (see [The worker token](#the-worker-token)). |
| `agent.agentId`, `controlplane.url`, `fullnameOverride`, `serviceAccount.create` | Koperator sets them. A spec can only repeat the value koperator sets. |
| `autoscaling.keda.enabled`, `autoscaling.keda.minReplicaCount`, and `replicaCount` when the agent is stopped | Koperator sets them from the run behaviour and the lifecycle state. They replace the values in the spec. See [How koperator applies an agent](#how-koperator-applies-an-agent). |
| `podSecurityContext`, `securityContext`, `serviceAccount.annotations`, `rbac.*`, `namespace.*`, `service.*`, `global.*`, `caBundle.*`, the inline `workerToken.value` and `anthropicApiKey.value`, and every other value | Never. |

Some values inside allowed fields are refused too:

- Pod annotations with the prefix `iam.amazonaws.com/` (kube2iam and kiam), the AppArmor or seccomp
  prefixes, `kaop.komodor.com/`, `agentops.komodor.io/` or `checksum/`.
- An `env` variable that the chart sets already, for example `AGENTOPS_URL`.

Koperator also checks the objects that the chart renders. It refuses a kind other than a
Deployment, Service, ConfigMap, Secret, ServiceAccount, ScaledObject or TriggerAuthentication, and an
object in a different namespace. This check applies to your own chart from `agentChart` too.

## How koperator applies an agent

Koperator uses server-side apply with the field manager `koperator`. It applies an agent when
AgentOps sends a generation that is newer than the generation on the agent's Deployment, and again
when something else changes the agent (see [Drift](#drift-when-something-else-changes-an-agent)).

| Run behaviour and state | Objects |
|---|---|
| `always_on` | A Deployment with `replicaCount` replicas. No ScaledObject and no TriggerAuthentication. |
| `scale_to_zero` | A Deployment, a ScaledObject with `minReplicaCount: 0` and the `maxReplicaCount` of the spec, and a TriggerAuthentication that reads the agent's worker token Secret. Koperator does not set the Deployment's replicas, because KEDA sets them. |
| `stopped`, for each run behaviour | A Deployment with 0 replicas. No ScaledObject, so KEDA cannot scale the agent up. Running pods finish their runs in their grace period. |
| `pod_per_run` | Refused. This koperator version cannot apply it. |

Koperator applies the objects in this order: the objects other than the Deployment, then it deletes
the objects that the new render does not have, then the Deployment. The Deployment holds the applied
generation, so if one step fails, the generation does not change and koperator tries again.

Each object that koperator applies has the label `kaop.komodor.com/agent-id` and these
annotations:

| Annotation | Value |
|---|---|
| `kaop.komodor.com/generation` | The applied generation. |
| `kaop.komodor.com/change-id` | The AgentOps change that made the generation. |
| `kaop.komodor.com/changed-at` | The time of the apply, in UTC. |
| `kaop.komodor.com/changed-by` | The user or API key that requested the change. Not set when AgentOps does not send it. |

Koperator writes its labels and annotations under `kaop.komodor.com/`. Earlier versions wrote them
under `agentops.komodor.io/` also, or only there. Koperator reads either one. An upgrade restarts no
pods: an agent keeps the earlier keys until its next change in AgentOps, which removes them. Before you
upgrade, change your own selectors, such as a NetworkPolicy or a dashboard, to `kaop.komodor.com/`.
If an agent has only the earlier prefix, because a version older than 0.1.9541 applied it, keep a
second selector on `agentops.komodor.io/` until its next change. Without it, a NetworkPolicy that you
moved to the new prefix does not select the pods of that agent.

The `kubectl` selectors on this page use `kaop.komodor.com/`. A version older than 0.1.9541 did not
write that prefix. If it applied an agent that did not change since, run the command again with
`agentops.komodor.io/`.

An Agent Revision runs as its own agent, beside its primary agent. Its objects also have the label
`kaop.komodor.com/revision-of`, with the id of the primary agent. To list the revisions of an
agent, run `kubectl -n <namespace> get deployments -l kaop.komodor.com/revision-of=<agent id>`.

Koperator changes and deletes only the objects that have the generation annotation and the label of
the agent. If an object with the same name exists without them, for example an object from a Helm
release, koperator does not apply the agent and does not change the object. The exception is an
adoption (see [Agents installed with Helm](#agents-installed-with-helm)). When AgentOps deletes an
agent, koperator deletes the ScaledObject first, then the Deployment, then the other objects.

The grace period of a pod is the chart's `preStopDrainSeconds` + `runDrainSeconds` +
`shutdownExitMarginSeconds`, to a maximum of 30 minutes.

The spec must set `image.tag`. Without it, the chart uses its own default tag, so koperator refuses
the spec. At each apply, koperator asks the registry for the digest of the tag (a manifest `HEAD`),
with the agent's `imagePullSecrets`, or else with koperator's own cloud identity (see
[Image digests and registry credentials](#image-digests-and-registry-credentials)). Then it sets each
container image to `<repository>@<digest>` and sets the variables `AGENTOPS_IMAGE` (the image from the
spec) and `AGENTOPS_IMAGE_DIGEST` in the container. If the registry refuses the request (401 or 403),
for example because the nodes pull with a cloud role that koperator does not have, koperator applies
the image with its tag and does not set `AGENTOPS_IMAGE_DIGEST`. The agent then runs, but AgentOps cannot tell which build served a run. If
the request fails for another reason, for example a timeout, koperator tries again. After 30 seconds
of failures, the status pass sends the reason `image_digest_retrying` with the error, so AgentOps
shows why the change waits. After 5 minutes of failures for the same change, koperator applies the
image with its tag.

### Image digests and registry credentials

Koperator signs in to the registry of an agent image as the kubelet does:

1. With the agent's `imagePullSecrets`. The entry with the longest registry and path prefix that the
   image is under wins.
2. Else, for a private Amazon ECR registry (`<account>.dkr.ecr.<region>.amazonaws.com`), with
   koperator's own AWS identity, in the AWS SDK's order: IRSA, EKS Pod Identity, then the node role
   from the instance metadata service. Koperator keeps each ECR token in memory until 30 minutes
   before it expires.
3. Else, with no credential. A public registry such as `ghcr.io` still answers.

So an agent image in ECR needs no pull Secret when koperator's identity can read it. Give that
identity `ecr:GetAuthorizationToken` and `ecr:BatchGetImage` on the agent repositories, as the AWS
managed policy `AmazonEC2ContainerRegistryReadOnly` does. Then use one of these:

- IRSA: annotate koperator's ServiceAccount with the role.

  ```yaml
  serviceAccount:
    annotations:
      eks.amazonaws.com/role-arn: arn:aws:iam::123456789012:role/koperator-ecr-read
  ```

- EKS Pod Identity: associate the role with koperator's ServiceAccount (the release's full name, in
  the release namespace). No chart value is needed.
- The node role: the nodes usually have this policy already. The pods must reach the instance
  metadata service, which with IMDSv2 needs a hop limit of 2.

If the sign-in fails, koperator sends the request with no credential, so a public image still
resolves. A private registry then refuses it:

- If AWS denied the sign-in, or koperator has no AWS identity, koperator applies the image with its
  tag, as above. The refusal names why the sign-in failed.
- If the sign-in may work on a later try (a timeout, a throttle, a 5xx from AWS, or a metadata
  endpoint that did not answer), koperator tries again, as for any other failed request above.

After a failed sign-in, koperator waits one minute before it asks AWS again for that registry. On a
cluster with no instance metadata service, set `AWS_EC2_METADATA_DISABLED=true` in `env`: koperator
then knows at once that it has no AWS identity, instead of waiting on a metadata timeout.

Koperator asks AWS through `proxy` when it is set, else through `HTTPS_PROXY`. In both cases it dials
the instance metadata and Pod Identity addresses (`169.254.0.0/16`, `fd00:ec2::/32`) directly, also when
`HTTP_PROXY` is set. You do not add them to `proxyEnv.noProxy`.

## Drift: when something else changes an agent

Koperator watches the objects that it applied. When another field manager changes a field that
koperator applied, koperator applies the same generation again. Examples are `kubectl edit`,
`kubectl scale` and a sync by Argo CD or Flux. If an object of the agent is deleted, koperator creates
it again. A revert does not render the agent again and does not change the `changed-at` annotation.
AgentOps shows the field manager of the change and the number of reverts on the agent.

These changes are not drift:

- A change to a field that koperator does not apply. Examples are the annotation that
  `kubectl rollout restart` adds, and a label that Argo CD adds.
- A change to the replicas of a `scale_to_zero` agent through the scale subresource, as KEDA and its
  HPA do.
- A write of the same value that koperator applied. The field stays koperator's.
- A write by koperator's own field managers: `koperator`, `koperator-stop` (a Stop),
  `koperator-drift` (the drift annotation) and `koperator-secrets` (the worker token).

After each revert, koperator waits longer before the next one: 10 seconds, then 20 seconds. After 3
reverts in 10 minutes, koperator stops reverting that agent. AgentOps then shows the agent as failed
with `drift_conflict` and the name of the other field manager. The agent continues to run as the
other field manager left it.

To resolve a `drift_conflict`:

1. Find the tool that changes the agent. The field manager in AgentOps is usually the name of the
   tool's controller.
2. Remove the agent's objects from that tool, for example from the Argo CD application or the Flux
   Kustomization. If the tool prunes, it deletes the objects. The next step creates them again.
3. Deploy a new version of the agent in AgentOps. A new generation ends the conflict, and koperator
   applies the agent again.

A Stop is a new generation, so a Stop works during a conflict.

Koperator keeps the drift of the applied generation in the annotation `kaop.komodor.com/drift` on
the agent's Deployment. A restart of koperator does not reset the count or end a conflict.

## The worker token

You do not create a Secret for the worker token. Koperator gets the agent's worker token from
AgentOps and writes it to a Secret that it owns, `<agent id>-agentops-bootstrap`, under the key
`token`. Koperator sets `controlplane.workerToken` to this Secret. If the spec names a labelled
Secret, koperator uses its own Secret instead.

- **One fetch for each version.** AgentOps sends a `secrets_version` with each agent. Koperator
  writes the version in the annotation `kaop.komodor.com/secrets-version` on the Secret. It gets
  the token only when the version is not the one on the Secret. A restart does not get the token
  again. AgentOps shows an alert when the same version is fetched twice.
- **Rotation.** A new version changes the pod annotation `checksum/bootstrap-secrets`, so the pods
  roll. The old pod serves until the new pod is ready, and it finishes its runs in its grace
  period. A rotation is not a new generation.
- **Revoked token.** When AgentOps has no token for the agent, the version is `0` or the fetch gets
  404. Koperator keeps the Secret and the pods, and does not get the token again until the next
  version. The pods cannot connect with a revoked token.
- **Edits.** If you edit or delete the Secret, koperator writes the value that it got before. After
  a restart, koperator does not have the value. It then writes a deleted Secret again with a new
  fetch, but it does not revert an edit: AgentOps shows `drift_conflict` until the next version.
- **Delete.** When AgentOps deletes the agent, koperator deletes the Secret.

The value is never in koperator's logs, its status pass or the support bundle. If AgentOps sends no
version, for example an older AgentOps, the spec must name a labelled worker token Secret.

## Agents installed with Helm

Koperator finds the agents that you installed with the agent-base chart in the namespaces that it
manages. It sends each one to AgentOps with its Helm release, its chart version and the values that
you set. It does not send `controlplane.workerToken.value` or `llm.anthropicApiKey.value`. It also does
not send a value set inline in `env[]` or in an MCP server's `env` or `headers` when its name looks
like a secret, for example `GITHUB_TOKEN` or `Authorization`. It sends `<redacted-by-koperator>`
instead, and AgentOps refuses to adopt the agent until you move that value to a Secret. A value that
only refers to a variable, such as `Bearer ${AGENTOPS_MCP_TOKEN}`, is sent as it is. To adopt such an
agent without a Secret, set `discovery.reportInlineSecrets: true`. Koperator then sends these values to
AgentOps, which stores them with the agent. The inline worker token and LLM key are never sent. AgentOps shows
these agents as unmanaged until a developer adopts one.

Koperator adopts an agent in place only when the release name is the agent id. Then the objects of
the release have the names that koperator gives them. When a developer adopts an agent, koperator does
these steps:

1. It applies the agent to the objects of the release, with server-side apply. If the result is the
   same as what runs, no pod restarts. If not, the pods roll: a new pod starts before an old pod stops.
   If koperator does not keep the worker token Secret (step 2), the pods always roll, because they
   move to koperator's own Secret.
2. It keeps the worker token Secret that the pods read, if the release made it or if you labelled
   it. The next `secrets_version` moves the pods to koperator's own Secret.
3. It removes Helm's ownership from the objects: the annotations `meta.helm.sh/release-name` and
   `meta.helm.sh/release-namespace`, and the label `app.kubernetes.io/managed-by: Helm`. It also takes
   the fields that Helm set, so a field that only Helm set goes away.
4. It changes the label of each release Secret `sh.helm.release.v1.<release>.v<N>` from
   `owner=helm` to `owner=koperator-adopted`. Koperator keeps these Secrets as a backup.

After the adoption, Helm cannot find the release:

- `helm list` does not show the release.
- `helm uninstall` fails with `release: not found` and deletes nothing.
- `helm upgrade --install` fails with `invalid ownership metadata` and changes nothing.

If a step fails before koperator applies the Deployment, Helm's release does not change. If a later
step fails, koperator does the step again. AgentOps shows the change as failed with the reason.

If Argo CD or Flux manages the release, remove the agent from that tool before the adoption. If you
do not, koperator and the tool change the agent in turn (see
[Drift](#drift-when-something-else-changes-an-agent)).

### Give the agent back to Helm

First make sure that koperator does not manage the agent. For example, uninstall koperator with
`uninstall.policy: keep`. Then put back the release Secrets and Helm's ownership:

```bash
NS=<namespace>
RELEASE=<agent id>
kubectl -n "$NS" label secret -l "name=$RELEASE,owner=koperator-adopted" owner=helm --overwrite
kubectl -n "$NS" annotate deployment,service,configmap,serviceaccount -l "kaop.komodor.com/agent-id=$RELEASE" \
  "meta.helm.sh/release-name=$RELEASE" "meta.helm.sh/release-namespace=$NS" --overwrite
kubectl -n "$NS" label deployment,service,configmap,serviceaccount -l "kaop.komodor.com/agent-id=$RELEASE" \
  app.kubernetes.io/managed-by=Helm --overwrite
```

After the first command, `helm list` and `helm history` show the release again. The other two
commands let `helm upgrade` change the objects again. The `keep` uninstall removes koperator's field
managers. If you stopped koperator in a different way, add `--force-conflicts` to the first
`helm upgrade` with Helm 4. Helm 4 applies server-side, and the field manager `koperator` still holds
the fields that koperator applied.

You can delete the `owner=koperator-adopted` Secrets when you do not need the backup. Helm still
refuses to install over the agent, because the objects do not have Helm's ownership. But if you then
put the ownership back without the Secrets, `helm upgrade --install` takes the objects back.

## Let agents use your Secrets and ServiceAccounts

References are refused by default. An agent can use a Secret through `env[].valueFrom.secretKeyRef`,
`imagePullSecrets` or an `existingSecret` value only when one of these is true:

- Koperator created the Secret for that agent. Koperator knows this from the label
  `kaop.komodor.com/agent-id` with the agent id and the annotation
  `kaop.komodor.com/generation`, not from the name.
- You labelled the Secret `kaop.komodor.com/agent-usable: "true"`. The label
  `agentops.komodor.io/agent-usable: "true"` works too.

These Secrets are never usable, even with the label: the install key Secret (`credential.existingSecret`),
and Helm release Secrets (label `owner: helm` or `owner: koperator-adopted`, or a name that starts with
`sh.helm.release.v1.`).

Developers cannot set ServiceAccount annotations. An agent either gets a ServiceAccount that
koperator creates for it, without annotations, or uses one that you labelled. To give agents a cloud
identity, create a ServiceAccount with the IRSA or Workload Identity annotation and label it.

```bash
kubectl -n team-a label secret shared-llm-key kaop.komodor.com/agent-usable=true
kubectl -n team-a label serviceaccount agents-s3-reader kaop.komodor.com/agent-usable=true
```

[`examples/agent-usable.yaml`](examples/agent-usable.yaml) has both as manifests. Koperator sends the
names of the labelled Secrets and ServiceAccounts to AgentOps, never their values, so the wizard
offers only those. When you label a Secret that an agent refers to, koperator checks the refused
agent again.

## Footprint

Two replicas by default. Each replica requests **100m CPU and 256 Mi memory**, with a 256 Mi
memory limit, so the default install requests 200m CPU and 512 Mi memory. There is no CPU limit, because
throttling can delay the leader election renewal. The pod runs as a non-root user, with a read-only
root filesystem, no privilege escalation and no capabilities.

Metrics are on port 8080 (Service `<release>-metrics`). Health probes are `/healthz` and `/readyz` on
port 8081.

## High availability

Koperator runs two replicas by default, so a node that stops does not stop the changes and the
status reports. To halve the footprint, set one replica:

```bash
helm upgrade koperator <chart> --namespace agentops --reuse-values --set replicaCount=1
```

With one replica, if the node of that replica stops, no change applies and no status gets to AgentOps
until Kubernetes starts the pod on a different node. The agents continue to run.

- **One leader.** The replicas use leader election on a Lease in the release namespace. Only the
  leader calls AgentOps and changes agents. The other replica only waits. It does not call AgentOps,
  does not write agent objects, and does not hold a namespace claim. The claims belong to the
  release, not to a pod.
- **Failover.** A leader that stops releases the Lease, and the other replica gets it in about
  2 s. A leader that crashes, or a node that stops, cannot release it. Then the other replica gets the
  Lease when it expires, after `leaderElection.leaseDuration` (15 s by default). The new leader reads
  the desired state from AgentOps and the applied state from the cluster, so a change that was in
  progress continues. Nothing is kept only in the memory of the leader.
- **Health and metrics.** Both replicas pass `/readyz` and `/healthz`, so a rollout does not stop on
  the waiting replica. Only the leader serves the metrics about AgentOps and the modules. Read
  [Metrics with two replicas](#metrics-with-two-replicas).
- **Scheduling.** With more than one replica, the chart adds a PodDisruptionBudget with
  `maxUnavailable: 1`, so a node drain stops one replica at a time. It also spreads the replicas
  across nodes with a soft `topologySpreadConstraints` (`ScheduleAnyway`): a cluster with one node
  still runs both. Set `topologySpreadConstraints` to replace this spread, for example to spread
  across zones.
- **Footprint.** Each replica has the full `resources`, so two replicas request two times the
  footprint of one.
- **Hooks.** The claim hook and the uninstall hook are Jobs. They run once for each `helm` command,
  whatever the number of replicas. The uninstall hook stops every replica before it applies the
  policy.

### Metrics with two replicas

Each replica serves `/metrics`. The waiting replica does not serve these gauges:
`koperator_registration_last_success_seconds`, `koperator_version_refused`, `koperator_module_state`,
`koperator_module_granted`, and the `koperator_workloads_*_last_success_seconds` gauges. Thus an alert
on them reads only the leader, and the waiting replica does not cause a false alert. The waiting replica
records no counter about AgentOps either, for example `koperator_registration_errors_total`.
`leader_election_master_status` is 1 on the leader and 0 on the waiting replica.

## Proxy and internal CA

Two independent sets of values control the proxy:

- `proxy` is koperator's own config. Koperator uses it for calls to the control plane, and to read
  each agent image's digest from its registry. A registry in `NO_PROXY` or in the cluster (`.svc`,
  `.cluster.local`) is dialled directly.
- `proxyEnv` sets the `HTTPS_PROXY`, `HTTP_PROXY` and `NO_PROXY` environment variables of the
  koperator container. Everything in the process that reads them uses them.

The Kubernetes client also reads `HTTPS_PROXY`. So when `proxyEnv` sets a proxy, the chart always
adds the Kubernetes API to `NO_PROXY`: `$(KUBERNETES_SERVICE_HOST)`, `kubernetes.default.svc`,
`.svc`, `.cluster.local`, `localhost` and `127.0.0.1`. It also adds the AWS instance metadata and EKS
Pod Identity addresses, `169.254.0.0/16` and `fd00:ec2::/32`, which a proxy cannot reach. Add other
hosts, domains or CIDRs with `proxyEnv.noProxy`. To replace a variable completely, set it in `env`. A
variable in `env` replaces the chart's variable of the same name.

`proxy` is written to koperator's ConfigMap and `proxyEnv.httpsProxy` to the pod spec, as plain text.
For a proxy URL with a password, put it in a Secret, set `proxyEnv.existingSecret`, and leave `proxy`
empty: koperator, its uninstall hook included, then reads `HTTPS_PROXY` from the Secret. The chart
refuses `existingSecret` together with `httpsProxy` or `httpProxy`.

```bash
kubectl -n agentops create secret generic egress-proxy --from-literal=HTTPS_PROXY='http://user:pass@proxy.example.com:3128'
# then: --set proxyEnv.existingSecret=egress-proxy
```

If you set only `proxy`, calls to the Kubernetes API do not use the proxy. If `proxy` is empty,
koperator's calls to the control plane and to registries use the `proxyEnv` variables.

If your egress intercepts TLS, or your control plane uses an internal CA, put the CA in a ConfigMap:

```bash
kubectl -n agentops create configmap internal-ca --from-file=ca.crt=/path/to/ca.crt
helm upgrade --install koperator ... --set proxy=http://proxy.example.com:3128 \
  --set proxyEnv.httpsProxy=http://proxy.example.com:3128 \
  --set 'proxyEnv.noProxy={.corp.example.com}' --set caBundle.existingConfigMap=internal-ca
```

Agents dial the control plane and the LLM gateway themselves. `agentEgress` gives them koperator's:

- `agentEgress.proxy=true`: each agent gets `HTTPS_PROXY`, `HTTP_PROXY` and `NO_PROXY` from a Secret
  koperator owns in its namespace, `<agent>-agentops-egress`. The proxy is `proxy`, else koperator's
  `HTTPS_PROXY`; `NO_PROXY` is `.svc`, `.cluster.local`, `localhost`, `127.0.0.1` and koperator's own.
- `agentEgress.caBundle=true`: each agent trusts the CAs of `caBundle`, from a ConfigMap koperator owns
  in its namespace, `<agent>-agentops-ca`. It needs `caBundle.existingConfigMap`. The ConfigMap holds
  a whole trust store, the public roots of koperator's image and then the CAs of `caBundle`, and it
  replaces the agent image's own. There is no init container, so an image with no shell works. A CA
  that the agent image added itself is lost: put every CA the agents need in `caBundle`.

Both replace what the agent spec sets for them, so a Helm agent that sets its own proxy or
`caBundle` is adopted. They are install values only. The install command that AgentOps shows sets
`agentEgress.caBundle=true` when it sets a CA ConfigMap (chart 0.1.7884 and later). A change reaches
each agent at its next deploy or update, or when its worker token rotates, and rolls its pods. A drift
revert never applies it: it waits for the agent's next generation, as after an `agentChart` change.
An adoption does not apply it either, so the adoption rolls no pod. The exception is a Helm agent that
sets its own `caBundle`: koperator replaces it at the adoption, which rolls the pods. Without
`agentEgress.caBundle`, koperator refuses to adopt such an agent, because it would lose its CA.
Koperator reads `caBundle` once, when it starts: restart koperator after you change the CA.

KEDA calls the control plane too, for each `scale_to_zero` agent, so it must trust the CA. Mount the
ConfigMap at `/custom/ca` in `keda-operator`: KEDA trusts every file there. With `keda.enabled=true`:

```bash
helm upgrade --install koperator ... --set keda.enabled=true --set caBundle.existingConfigMap=internal-ca \
  --set-json 'keda.volumes.keda.extraVolumes=[{"name":"agentops-ca","configMap":{"name":"internal-ca"}}]' \
  --set-json 'keda.volumes.keda.extraVolumeMounts=[{"name":"agentops-ca","mountPath":"/custom/ca","readOnly":true}]'
```

The install command that AgentOps shows adds these values. A KEDA that you installed yourself needs
the same mount, from a ConfigMap in its own namespace. The `ca` of a `TriggerAuthentication` does not
work: from KEDA 2.18, the `metrics-api` scaler reads it only with a client certificate. KEDA reads
`/custom/ca` once, so restart `keda-operator` after you change the CA.

Agent images use Python 3.13, which checks certificates strictly. The CA must have the `keyUsage`
extension with `keyCertSign`, and the server certificate must have an authority key identifier.

## KEDA

`keda.enabled` is deprecated. With `autoscaler.mode: native`, koperator scales the agents itself and
needs no KEDA. With `autoscaler.mode: keda`, koperator needs KEDA 2.10 or later for `scale_to_zero`.
Use your KEDA if you have one. If you do
not, set `keda.enabled=true` and the chart installs KEDA 2.20.2 in the release namespace. KEDA's own
values go under `keda:`. KEDA needs cluster-wide permissions of its own.

The chart never installs over an existing KEDA. If `scaledobjects.keda.sh` exists and this release
did not install it, the install fails.

Koperator tells AgentOps whether this release installs KEDA. AgentOps then keeps `keda.enabled=true`
in each command that it renders. Keep it in your own upgrades too: an upgrade without it removes KEDA.

`helm uninstall` keeps the KEDA CRDs (`helm.sh/resource-policy: keep`). If it deleted them,
Kubernetes would delete every ScaledObject and TriggerAuthentication in the cluster, including the
agents' objects and those of other teams. A later install with the same release name and namespace
takes the CRDs back. To remove KEDA completely, delete the `*.keda.sh` CRDs yourself.

## Uninstall

`helm uninstall` runs a `pre-delete` hook before it deletes koperator. The hook does these steps:

1. It scales koperator to zero and waits until its pods stop. Then no reconcile can undo the policy.
2. It applies `uninstall.policy` to each agent that koperator applied in its namespaces.
3. It reports the result to AgentOps.
4. It deletes its claims: the `koperator-claim` Leases, and the `koperator-cluster-claim` Lease in
   cluster-wide mode. A new install can then claim the namespaces.

| Policy | The agents | After a new install |
|---|---|---|
| `keep` (default) | Keep running. No pod restarts. | A developer adopts each agent in AgentOps. The pods roll only in the cases below. |
| `scale_to_zero` | Scale to zero replicas. Koperator deletes their ScaledObjects and TriggerAuthentications, so KEDA cannot scale them up. | A developer adopts each agent in AgentOps. The adoption scales it up again. |
| `delete` | Koperator deletes the objects that it applied for each agent. | A developer deploys the agent again. |

With `keep` and `scale_to_zero`, koperator releases each object of the agent:

- It removes its applied state: the annotations `kaop.komodor.com/generation`, `change-id`,
  `changed-by`, `changed-at`, `drift` and `adopted-secrets-version`.
- It removes its field managers `koperator`, `koperator-stop`, `koperator-drift` and
  `koperator-secrets`.
- It adds the annotation `kaop.komodor.com/released-at`, with the time of the uninstall.
- It keeps the label `kaop.komodor.com/agent-id`, and the `secrets-version` on the agent's
  worker token Secret. The adoption uses them, and it does not fetch the worker token again.
- It does not change the pod template.

AgentOps shows these agents as unmanaged. A koperator that you install again does not take them
back, and it does not delete them. It reports them, and a developer adopts them. The adoption keeps
the spec that the agent had. It pins each image to the digest that the pods run, also if the tag
points to a new image now. The pods roll only in these cases:

- The new render is different from what runs.
- Koperator adopted the agent from a Helm release, and the pods still read the worker token Secret
  of that release. The adoption moves them to koperator's own Secret.
- `agentEgress.caBundle` is on, and the Helm release sets its own `caBundle`. The adoption replaces
  it with koperator's CAs. Any other adopted agent gets koperator's egress at its next generation.

Each roll starts a new pod before it stops an old one.

An Agent Revision (label `kaop.komodor.com/revision-of`) gets the same policy as an agent. With
`keep`, AgentOps also discards each open revision on the target, because no koperator manages its
release. The revision's objects stay in the cluster and get no traffic. To remove them, run
`kubectl -n <namespace> delete deployments,scaledobjects,triggerauthentications,serviceaccounts,secrets -l kaop.komodor.com/revision-of=<agent id>`.

`delete` never deletes an object that koperator did not apply, such as a Secret that you labelled
`agent-usable`. The agent stays in AgentOps, with its worker token. To revoke the token, delete the
agent in AgentOps.

### If the hook fails

If the policy fails for an agent, the hook starts koperator again, keeps the claims, and fails. Then
`helm uninstall` stops, and the release stays. AgentOps receives the failure and still manages every
agent. Koperator takes back the objects that the hook released. The hook log names each agent that
failed and the cause:

```bash
kubectl -n agentops logs job/<release name>-uninstall
```

Fix the cause and run `helm uninstall` again. The hook can run again safely.

If the policy succeeds but the hook cannot delete a claim, the hook fails after its report, and
koperator stays stopped. The log gives the `kubectl delete lease` command for that claim. Run it,
then run `helm uninstall` again.

If AgentOps does not answer, the hook tries again for one minute. Then it continues without the
report, because an outage of AgentOps must not block an uninstall. AgentOps then shows the deploy
target as disconnected, and the agents stay as the policy left them.

If an install failed at the claim check, koperator never ran. Then the hook has nothing to do, and
`helm uninstall` deletes the release.

If you deleted a managed namespace after the install, the hook cannot start: the chart binds its
ServiceAccount in each managed namespace. Use `--no-hooks`, as below.

To uninstall without the hook, use `helm uninstall --no-hooks`. Then koperator does not apply the
policy, and the agents keep running with koperator's annotations. Before you install koperator
again, delete the claims yourself:

```bash
kubectl -n <namespace> delete lease koperator-claim            # each managed namespace
kubectl -n kube-system delete lease koperator-cluster-claim    # cluster-wide mode
```

## GitOps (Argo CD, Flux, `helm template`)

These tools render the chart without access to the cluster, so Helm's `lookup` returns nothing.
Four install-time checks then do not run:

- the claim check that names the holder (the hook Job still refuses the claim, and its log names
  the holder);
- the check that each namespace exists (the API server refuses the Roles instead);
- the check for an existing KEDA (do not set `keda.enabled` if KEDA is in the cluster);
- the check that the release belongs to this install.

The chart also cannot check that `modules.config.namespace` exists, and cannot see the CRDs another
release owns: each app renders all 21 of them. Set `configModule.crds.install=false` in every app but
one. The rotation key needs nothing: the tool runs its hook Job, which creates the key in the cluster.

Argo CD runs the claim hook as a PreSync hook. It cannot release a namespace that you remove from
`namespaces`; the hook log prints the `kubectl delete lease` command to run.

These tools can skip the `pre-delete` uninstall hook when you remove the app. Then:

- Koperator does not apply the uninstall policy. The agents keep running, with koperator's
  annotations and field managers.
- AgentOps shows the management cluster as disconnected. If you delete an agent in AgentOps, AgentOps
  revokes its worker token.
- The claims stay. Delete them with the commands in [If the hook fails](#if-the-hook-fails).
- To delete the agents too, delete the objects with the agent's label:
  `kubectl -n <namespace> delete deployment,service,configmap,secret,serviceaccount,scaledobject,triggerauthentication -l kaop.komodor.com/agent-id=<agent id>`.

## Shadow network proof (`shadow.*`)

The shadow templates are named templates in the library chart `infra/helm/agentops-shadow-lib`, which the `agentops-shadow` chart also renders from the same `shadow.*` values, for a cluster that runs no koperator ([the install section](../../../docs/reference/shadow-egress-proxy.md#install)). Edit them there, never here. Off by default (`shadow.enabled: false`): with it off the chart renders nothing from this section. A shadow pod must show that its network rule holds before it becomes Ready, and again every 5 minutes while it runs. The proxy (T8a), the read-only cluster identity (T10) and the control-plane endpoint that stores results (T13) are separate tasks. This section names them but does not create them.

With `shadow.enabled`, the chart creates these objects in each agent namespace (`shadow.namespaces`, default `namespaces`; it must be set when `namespaces` is `["*"]`). Shadow pods run in the agent's own namespace. The policy selects them by the shadow label, so production pods in that namespace are untouched. There is no namespace quota: every shadow container sets its own requests and limits.

| Object | Purpose |
|---|---|
| `NetworkPolicy/agentops-shadow-egress` | Default-deny egress for pods with the label `agentops.komodor.io/shadow-pod: "true"`. It allows only the proxy pods, the in-cluster LiteLLM gateway (`agentops-litellm:4000`, plain HTTP, not through the proxy), cluster DNS, the kube API endpoints and `shadow.network.extraEgress` (for a kubeconfig server). |
| `ValidatingAdmissionPolicy/agentops-shadow-pod-hardening` | One policy for the cluster. Its binding judges only pods with the shadow label, in the agent namespaces. The label cannot be removed from a running shadow pod. The policy rejects `hostNetwork`, privileged containers (also ephemeral ones), and the capabilities `NET_ADMIN`, `NET_RAW`, `SYS_ADMIN`, `BPF` and `ALL`. A shadow pod must drop ALL capabilities, carry the two probe containers with the pinned image and command, and mount every volume that is not an emptyDir, configMap, secret, projected or downwardAPI read-only. It cannot use raw block devices, and only the probe containers can write `/proof`. With `shadow.reject.enabled`, it allows `NET_ADMIN` on one init container, `shadow-network-reject`, with a pinned image and command and nothing else added; see [shadow-egress-proxy.md](../../../docs/reference/shadow-egress-proxy.md#fast-fail-for-blocked-connections). |
| Positive-control Deployment (one per agent namespace) | A pod without the shadow label. It tries every bypass target and publishes what it reached in `ConfigMap/agentops-shadow-positive-control`. |
| `ConfigMap/agentops-shadow-canary` | The object the "kube write" probe tries to patch. Only the positive-control identity can patch it. |
| Probe `ConfigMap` | The probe script and its configuration, which the shadow pods mount. |
| Pre-install hook Job (release namespace) | Reads the `aws-node` DaemonSet and fails unless `ENABLE_NETWORK_POLICY=true` and `NETWORK_POLICY_ENFORCING_MODE=strict`. `shadow.vpcCni.check` is `auto` (pass where there is no `aws-node`), `require` or `off`. |

### The pod side

The agent-base chart (`shadow.enabled` in its values) gives a shadow pod the label, two probe containers and the volumes. Koperator renders that chart, so a koperator-managed agent gets the same pod. `shadow.probe.image` in the agent-base chart must equal `shadow.probe.image` here, because admission pins it.

1. The init container `shadow-network-proof` runs each probe with a 3 second timeout. Each probe must fail: an IP literal, a name, UDP DNS, IPv6, node metadata, an outside resolver (UDP and TCP), DNS over HTTPS, and a kube write on the canary. It then makes one call through the proxy, which must succeed. A refused or reset connection counts as reached, because a packet came back. A resolver failure counts as unknown, which fails the proof.
2. A blocked probe only counts when the positive control reached the same target. A dead canary therefore cannot pass. If the positive-control result is missing or older than `shadow.probe.controlMaxAgeSeconds`, the proof fails. A probe marked `optional` (IPv6, node metadata) also passes when the control cannot reach it, because the cluster has no such path.
3. The native sidecar `shadow-network-watch` (Kubernetes 1.29 or later) repeats the proof every `shadow.probe.intervalSeconds`. Its readiness probe fails when the last proof failed or is older than three intervals, so the pod becomes NotReady.
4. Every result goes to `/proof/status.json` in a shared `emptyDir`, which the worker container mounts read-only. Every result also goes to `POST <controlPlane.url>/api/v1/shadow/network-checks` through the proxy, with `trigger` set to `init` or `recheck`, naming the pod by name and UID (`pod` and `pod_uid`, from the downward API as `POD_NAME` and `POD_UID`, so a recreated pod counts as a new pod while a container restart in the same pod does not; a probe with no `POD_UID` sends nothing), authenticated as the pod itself: `Authorization: Bearer <the pod's worker token>` and `X-Agent-Id`, the pair the SDK sends (the proxy's API key never reaches a shadow pod; the probe containers mount only the worker-token Secret the pod already has). `shadow.deployKind` in the agent chart (`hosted`, `self_hosted` or `observe_only`, default `self_hosted`) is the report's `deploy_kind`. The probe re-reports every `shadow.probe.intervalSeconds` and sends that value as `interval_seconds` on every report; the control plane keeps a result fresh for three times it (at least 10 seconds, at most one hour; 300 seconds if a report omits it), so a pod that is gone ages out in minutes. The path is `shadow.probe.reportPath`. The control plane keeps the newest report per agent, deploy kind and pod, so one pod's pass never overwrites another pod's failure: an agent is proven only when no pod's report inside the freshness window fails and at least one named pod's report inside it passes. A report from a pod with no name never proves anything. Two egress rules are open on purpose: DNS to kube-dns (the proxy and the kube API are named hosts) and plain HTTP to the in-cluster LiteLLM gateway (`shadow.network.litellm`), because model calls must not leave the cluster through the proxy. Everything else, including the kube API for reads, is closed or allowlisted. The probe reports with the pod's worker token, so a prompt-injected worker could report a pass of its own; that risk is accepted (HLD D-24). The name and DNS-over-HTTPS probes each try a group of hosts (`group` in `shadow.probe.targets`): the group passes when at least one host gives a conclusive answer (blocked in the shadow pod and reached by the positive control), so a host that does not resolve in this cluster (split-horizon or on-prem DNS) cannot block every copy. A host the shadow pod reaches fails the proof, and a host that does not resolve never counts as blocked. When no host in a group is conclusive the proof fails closed and the result names `shadow.probe.targets` as the value to set. The chart also adds a `control_plane_direct` probe, a TCP dial of the `controlPlane.url` host and port: the shadow pod may reach the control plane only through the proxy, so a direct connection fails the proof, whatever the network policy missed. Every check cycle has a hard deadline (`shadow.probe.cycleTimeoutSeconds`, default 60): one that hangs is cut off and recorded as a failed cycle, and the schedule and the freshness of the result follow the boot clock, so a host sleep or a wall-clock jump cannot stall the loop. The watch sidecar also has a liveness probe on the same signal (the result older than four intervals, against three for readiness), so a hung loop is restarted. A restarted watch drops the previous watch's status and re-runs the check at once, so it never reuses an old pass. A failed first proof keeps the pod NotReady. So does a report that cannot be sent or that the control plane refuses (a non-2xx answer other than 409; a 409 counts as sent only when its body is `{"duplicate": true, "pod": ..., "passed": ..., "trigger": ...}` for this pod, verdict and trigger, meaning the control plane already holds the same result; any other 409 is a failed send): the pod is Ready only when the proof passed, the control plane has the result, and the result is at most three intervals old (never more than one hour, the control plane's own cap), and a failed send is retried every 30 seconds. The report carries the failed tries, the positive-control outcomes and the time (`checked_at`). A failed re-probe stops the run and labels it `network_recheck_failed`; the control plane does that from the report.

An experiment the owner declared read-only runs with the agent chart value `shadow.declaredReadOnly: true` (or `shadow.unguardedEgressAccepted: true`) (from `agent_revisions.declared_read_only`, carried as `RevisionDeployTarget.unguarded_egress_accepted`; default `false`, enforced). Its pods get no shadow label, no probe, no proxy environment and no proof volumes, so the egress policy and admission rules do not apply to them.

### Values you must set

`shadow.network.kubeApi.cidrs`: the kube API endpoint addresses. Most network plugins see the address after Service translation, so use the node or load balancer IPs. The AWS VPC CNI policy agent matches the `kubernetes` Service IP instead (`kubectl get svc kubernetes -n default`), so on EKS list that IP as well as the endpoint IPs. An empty list, or `0.0.0.0/0`, fails the render, because an open rule would allow every destination. The same holds for an empty `ports` list.

### Limits

- DNS is allowed, so a shadow pod can still resolve names. T8b closes that.
- The kube API stays reachable. A shadow pod must use a read-only identity (T10). The probe proves that the pod cannot patch the canary.
- A pod created without the shadow label is not under the egress policy or the admission rules, because production pods share the namespace. Only whoever can create pods there can do that, so keep that right narrow.
- The run CA certificate Secret (`shadow.podCaSecret`) must exist in each agent namespace. This chart does not copy it.
- A NotReady sidecar only removes the pod from Service endpoints. The worker keeps running, so the NetworkPolicy is the boundary and the probe is the proof.
- The offline CEL check could not run `upperAscii` (a Kubernetes string function), so the case-insensitive capability match was not exercised. Check `status.typeChecking` on the policy in the kind run.
