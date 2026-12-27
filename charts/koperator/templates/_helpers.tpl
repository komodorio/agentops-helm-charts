{{- define "koperator.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "koperator.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := include "koperator.name" . -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "koperator.labels" -}}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version | replace "+" "_" }}
{{ include "koperator.selectorLabels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/component: koperator
{{- end -}}

{{- define "koperator.selectorLabels" -}}
app.kubernetes.io/name: {{ include "koperator.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "koperator.serviceAccountName" -}}
{{- include "koperator.fullname" . -}}
{{- end -}}

{{- define "koperator.claimName" -}}
{{- printf "%s-claim" (include "koperator.fullname" . | trunc 57 | trimSuffix "-") -}}
{{- end -}}

{{- define "koperator.namespacesName" -}}
{{- printf "%s-namespaces" (include "koperator.fullname" . | trunc 52 | trimSuffix "-") -}}
{{- end -}}

{{- define "koperator.rotationKeyName" -}}
{{- printf "%s-rotation-key" (include "koperator.fullname" . | trunc 50 | trimSuffix "-") -}}
{{- end -}}

{{- define "koperator.uninstallName" -}}
{{- printf "%s-uninstall" (include "koperator.fullname" . | trunc 53 | trimSuffix "-") -}}
{{- end -}}

{{- /* Names outside the release namespace are shared by every install, so they carry the release namespace. */ -}}
{{- define "koperator.scopedName" -}}
{{- printf "%s-%s" .Release.Namespace (include "koperator.fullname" .) | trunc 240 | trimSuffix "-" -}}
{{- end -}}

{{- /* The Lease holder: unique in the cluster, and known before koperator registers. */ -}}
{{- define "koperator.holder" -}}
{{- printf "%s/%s" .Release.Namespace .Release.Name -}}
{{- end -}}

{{- define "koperator.clusterWide" -}}
{{- if and (eq (len .Values.namespaces) 1) (eq (first .Values.namespaces) "*") -}}true{{- end -}}
{{- end -}}

{{- /* Never managed, in either mode: the same list as koperator's `Config.Denied`, so a value the
       chart accepts never stops koperator at start (check_koperator_chart_refusals.sh). */ -}}
{{- define "koperator.deniedNamespaces" -}}
{{- concat (list "kube-system" "kube-public" "kube-node-lease" .Release.Namespace) .Values.deniedNamespaces | uniq | toJson -}}
{{- end -}}

{{- define "koperator.leaderElectionNamespace" -}}
{{- .Values.leaderElection.namespace | default .Release.Namespace -}}
{{- end -}}

{{- define "koperator.image" -}}
{{- $tag := .Values.image.tag | default .Chart.AppVersion -}}
{{- if not $tag -}}
{{- fail "image.tag is required: a published chart sets appVersion to its image tag, so an empty one means this chart was packaged by hand" -}}
{{- end -}}
{{- if .Values.image.registry -}}
{{- printf "%s/%s:%s" .Values.image.registry .Values.image.repository $tag -}}
{{- else -}}
{{- printf "%s:%s" .Values.image.repository $tag -}}
{{- end -}}
{{- end -}}

{{- /* client-go reads HTTPS_PROXY too, so NO_PROXY must keep the Kubernetes API direct. Kubernetes expands
       $(KUBERNETES_SERVICE_HOST), the API address client-go dials in-cluster. The AWS instance metadata and
       EKS Pod Identity addresses are node-local: a proxy cannot reach them. */ -}}
{{- define "koperator.noProxy" -}}
{{- $defaults := list "$(KUBERNETES_SERVICE_HOST)" "kubernetes.default.svc" ".svc" ".cluster.local" "localhost" "127.0.0.1" "169.254.0.0/16" "fd00:ec2::/32" -}}
{{- concat $defaults .Values.proxyEnv.noProxy | uniq | join "," -}}
{{- end -}}

{{- /* The proxy variables of koperator's containers, as a YAML list. existingSecret keeps the proxy URL,
which may hold a password, out of the pod spec and the release values. */}}
{{- define "koperator.proxyEnv" -}}
{{- $env := list }}
{{- with .Values.proxyEnv.existingSecret }}
{{- if or $.Values.proxyEnv.httpsProxy $.Values.proxyEnv.httpProxy }}
{{- fail "proxyEnv.existingSecret: set the proxy URLs in the Secret or in proxyEnv.httpsProxy and proxyEnv.httpProxy, not both" }}
{{- end }}
{{- $env = append $env (dict "name" "HTTPS_PROXY" "valueFrom" (dict "secretKeyRef" (dict "name" . "key" "HTTPS_PROXY"))) }}
{{- $env = append $env (dict "name" "HTTP_PROXY" "valueFrom" (dict "secretKeyRef" (dict "name" . "key" "HTTP_PROXY" "optional" true))) }}
{{- end }}
{{- with .Values.proxyEnv.httpsProxy }}
{{- $env = append $env (dict "name" "HTTPS_PROXY" "value" .) }}
{{- end }}
{{- with .Values.proxyEnv.httpProxy }}
{{- $env = append $env (dict "name" "HTTP_PROXY" "value" .) }}
{{- end }}
{{- if $env }}
{{- $env = append $env (dict "name" "NO_PROXY" "value" (include "koperator.noProxy" .)) }}
{{- end }}
{{- toYaml $env }}
{{- end -}}

{{- define "koperator.credentialPath" -}}
{{- printf "/etc/koperator/credential/%s" .Values.credential.key -}}
{{- end -}}

{{- define "koperator.caBundlePath" -}}
{{- printf "/etc/koperator/ca/%s" .Values.caBundle.key -}}
{{- end -}}

{{- define "koperator.agentChartPath" -}}
{{- printf "/etc/koperator/agent-chart/%s" .Values.agentChart.key -}}
{{- end -}}

{{- /* The config file koperator reads with --config. Empty values are left out, so koperator's defaults apply.
       CI fails when this misses a config key. */ -}}
{{- define "koperator.config" -}}
{{- $guardrails := dict -}}
{{- range $key, $value := .Values.guardrails -}}
{{- if not (or (kindIs "invalid" $value) (and (kindIs "string" $value) (eq $value "")) (and (kindIs "slice" $value) (eq (len $value) 0))) -}}
{{- $_ := set $guardrails $key $value -}}
{{- end -}}
{{- end -}}
{{- $modules := deepCopy .Values.modules -}}
{{- $_ := set $modules "harbor" (include "koperator.harbor" . | fromYaml) -}}
{{- $config := dict
  "controlPlane" (dict "url" (tpl .Values.controlPlane.url .) "allowInClusterHttp" .Values.controlPlane.allowInClusterHttp)
  "credential" (dict "path" (include "koperator.credentialPath" .) "secretName" .Values.credential.existingSecret "secretNamespace" .Release.Namespace)
  "namespaces" .Values.namespaces
  "clusterClaim" (dict "namespace" .Values.clusterClaim.namespace "holder" (include "koperator.holder" .))
  "uninstall" .Values.uninstall
  "discovery" .Values.discovery
  "logLevel" .Values.logLevel
  "modules" $modules
  "autoscaler" (dict "mode" ((.Values.autoscaler).mode | default "auto"))
-}}
{{- if $guardrails -}}{{- $_ := set $config "guardrails" $guardrails -}}{{- end -}}
{{- if and .Values.shadow.enabled .Values.shadow.proxy.preloadImage -}}{{- $_ := set $config "shadowProxyImage" .Values.shadow.proxy.preloadImage -}}{{- end -}}
{{- if .Values.shadow.enabled -}}{{- $shadowNs := .Values.shadow.namespaces | default .Values.namespaces -}}{{- if not (has "*" $shadowNs) -}}{{- $_ := set $config "shadowNamespaces" $shadowNs -}}{{- end -}}{{- end -}}
{{- with .Values.deniedNamespaces -}}{{- $_ := set $config "deniedNamespaces" . -}}{{- end -}}
{{- with .Values.proxy -}}{{- $_ := set $config "proxy" . -}}{{- end -}}
{{- if .Values.caBundle.existingConfigMap -}}{{- $_ := set $config "caBundle" (include "koperator.caBundlePath" .) -}}{{- end -}}
{{- if .Values.agentChart.existingConfigMap -}}{{- $_ := set $config "agentChart" (include "koperator.agentChartPath" .) -}}{{- end -}}
{{- with .Values.registry -}}{{- $_ := set $config "registry" . -}}{{- end -}}
{{- if or .Values.agentEgress.proxy .Values.agentEgress.caBundle -}}{{- $_ := set $config "agentEgress" (dict "proxy" .Values.agentEgress.proxy "caBundle" .Values.agentEgress.caBundle) -}}{{- end -}}
{{- if .Values.keda.enabled -}}{{- $_ := set $config "keda" (dict "managed" true) -}}{{- end -}}
{{- if .Values.createNamespaces -}}{{- $_ := set $config "createNamespaces" true -}}{{- end -}}
{{- /* One lease per release: koperators that share a namespace and a lease name elect one leader among them all. */ -}}
{{- $_ := set $config "leaderElection" (merge (deepCopy (.Values.leaderElection | default dict)) (dict "leaseName" (include "koperator.fullname" .))) -}}
{{- $telemetry := dict "enabled" .Values.telemetry.enabled -}}
{{- with .Values.telemetry.otlpEndpoint -}}{{- $_ := set $telemetry "otlpEndpoint" . -}}{{- end -}}
{{- $_ := set $config "telemetry" $telemetry -}}
{{- toYaml $config -}}
{{- end -}}

{{- /* modules.harbor; when on, its adapter image defaults follow image.registry, so a mirror serves both images. */ -}}
{{- define "koperator.harbor" -}}
{{- $harbor := deepCopy (.Values.modules.harbor | default dict) -}}
{{- $repository := printf "%s/kaop-harbor-adapter" .Values.image.registry -}}
{{- if $harbor.enabled -}}
{{- if not $harbor.adapterImage -}}{{- $_ := set $harbor "adapterImage" (printf "%s:latest" $repository) -}}{{- end -}}
{{- if not $harbor.adapterImages -}}{{- $_ := set $harbor "adapterImages" (list $repository) -}}{{- end -}}
{{- end -}}
{{- toYaml $harbor -}}
{{- end -}}

{{- /* An image reference without its digest and tag, as koperator's config.ImageRepository. */ -}}
{{- define "koperator.imageRepository" -}}
{{- regexReplaceAll ":[^:/]*$" (regexReplaceAll "@.*$" . "") "" -}}
{{- end -}}

{{- /* What the schema cannot say. Each failure here would otherwise surface as a pod that does not start. */ -}}
{{- define "koperator.validate" -}}
{{- $url := tpl (required "controlPlane.url is required, for example https://kaop.komodor.com" .Values.controlPlane.url) . -}}
{{- include "agentops-shadow.requireSafeControlPlaneUrl" . -}}
{{- if and .Values.agentEgress.caBundle (not .Values.caBundle.existingConfigMap) -}}
{{- fail "agentEgress.caBundle needs caBundle.existingConfigMap: koperator gives agents the CAs it trusts" -}}
{{- end -}}
{{- if and .Values.agentEgress.proxy (not (or .Values.proxy .Values.proxyEnv.httpsProxy (.Values.proxyEnv).existingSecret)) -}}
{{- fail "agentEgress.proxy needs a proxy: set proxy, proxyEnv.httpsProxy or proxyEnv.existingSecret" -}}
{{- end -}}
{{- $_ := required "credential.existingSecret is required: create a Secret with the install key in the release namespace and name it here" .Values.credential.existingSecret -}}
{{- if and .Values.modules.workloads.enabled (not .Values.namespaces) -}}
{{- fail "namespaces: at least one is required when modules.workloads.enabled is true" -}}
{{- end -}}
{{- if and .Values.modules.workloads.enabled (not .Values.modules.autoscaling.enabled) (eq ((.Values.autoscaler).mode | default "auto") "native") -}}
{{- fail "autoscaler.mode native needs modules.autoscaling.enabled: without the autoscaling module nothing scales the scale_to_zero agents. Turn it on, or set autoscaler.mode keda" -}}
{{- end -}}
{{- $clusterWide := include "koperator.clusterWide" . -}}
{{- if (.Values.modules.harbor).enabled -}}
{{- if or $clusterWide (not .Values.namespaces) -}}
{{- fail "modules.harbor.enabled needs namespaces listed: the chart creates the adapter's ServiceAccount and Role in each, and cannot in cluster-wide mode" -}}
{{- end -}}
{{- $harbor := include "koperator.harbor" . | fromYaml -}}
{{- range $harbor.adapterImages -}}
{{- if ne . (include "koperator.imageRepository" .) -}}
{{- fail (printf "modules.harbor.adapterImages: %q must be a repository, without a tag or digest" .) -}}
{{- end -}}
{{- end -}}
{{- if not (has (include "koperator.imageRepository" $harbor.adapterImage) $harbor.adapterImages) -}}
{{- fail (printf "modules.harbor.adapterImage %q is not from a repository in modules.harbor.adapterImages" $harbor.adapterImage) -}}
{{- end -}}
{{- end -}}
{{- $denied := include "koperator.deniedNamespaces" . | fromJsonArray -}}
{{- range .Values.deniedNamespaces -}}
{{- if not (regexMatch "^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$" .) -}}
{{- fail (printf "deniedNamespaces: %q is not a valid namespace name" .) -}}
{{- end -}}
{{- end -}}
{{- if not (regexMatch "^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$" .Values.clusterClaim.namespace) -}}
{{- fail (printf "clusterClaim.namespace: %q is not a valid namespace name" .Values.clusterClaim.namespace) -}}
{{- end -}}
{{- $seen := dict -}}
{{- range .Values.namespaces -}}
{{- if eq . "*" -}}
{{- if not $clusterWide -}}
{{- fail "namespaces: \"*\" selects every namespace and must be the only entry" -}}
{{- end -}}
{{- else -}}
{{- if not (regexMatch "^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$" .) -}}
{{- fail (printf "namespaces: %q is not a valid namespace name" .) -}}
{{- end -}}
{{- if has . $denied -}}
{{- fail (printf "namespaces: %q is denied. Koperator never manages %s" . (join ", " $denied)) -}}
{{- end -}}
{{- end -}}
{{- if hasKey $seen . -}}
{{- fail (printf "namespaces: %q is listed twice" .) -}}
{{- end -}}
{{- $_ := set $seen . true -}}
{{- end -}}
{{- range .Values.forceClaim -}}
{{- if not (or $clusterWide (eq . "*") (has . $.Values.namespaces)) -}}
{{- fail (printf "forceClaim: %q is not in namespaces %v" . $.Values.namespaces) -}}
{{- end -}}
{{- end -}}
{{- include "koperator.validateCluster" . -}}
{{- end -}}

{{- /* Checks against the live cluster. `lookup` returns nothing under `helm template` and Argo CD, so
       there the claim Job and the API server are the only checks. kube-system tells the two apart. */ -}}
{{- define "koperator.validateCluster" -}}
{{- if lookup "v1" "Namespace" "" "kube-system" -}}
{{- $holder := include "koperator.holder" . -}}
{{- $clusterLease := lookup "coordination.k8s.io/v1" "Lease" .Values.clusterClaim.namespace "koperator-cluster-claim" -}}
{{- $clusterHolder := ($clusterLease.spec | default dict).holderIdentity | default "" -}}
{{- if and .Values.modules.workloads.enabled $clusterHolder (ne $clusterHolder $holder) (not (has "*" .Values.forceClaim)) -}}
{{- fail (printf "the cluster is managed by cluster-wide koperator release %q (Lease %s/koperator-cluster-claim). Uninstall that koperator, or take the cluster claim over: --set 'forceClaim={*}'" $clusterHolder .Values.clusterClaim.namespace) -}}
{{- end -}}
{{- range (ternary (list) .Values.namespaces (or (eq (include "koperator.clusterWide" .) "true") .Values.namespacesCreatedByParent)) -}}
{{- if not (or (and $.Values.modules.workloads.enabled $.Values.createNamespaces) (lookup "v1" "Namespace" "" .)) -}}
{{- if $.Values.modules.workloads.enabled -}}
{{- fail (printf "namespace %q does not exist. Create it, then install again, or let koperator create it: --set createNamespaces=true" .) -}}
{{- end -}}
{{- fail (printf "namespace %q does not exist. Create it, then install again" .) -}}
{{- end -}}
{{- $lease := lookup "coordination.k8s.io/v1" "Lease" . "koperator-claim" -}}
{{- $current := ($lease.spec | default dict).holderIdentity | default "" -}}
{{- if and $.Values.modules.workloads.enabled $current (ne $current $holder) (not (has . $.Values.forceClaim)) -}}
{{- fail (printf "namespace %q is already managed by koperator release %q. Uninstall that koperator, or add the namespace to forceClaim to take it over: --set 'forceClaim={%s}'" . $current .) -}}
{{- end -}}
{{- end -}}
{{- if .Values.modules.config.enabled -}}
{{- $configNamespace := include "koperator.configNamespace" . -}}
{{- if and (ne $configNamespace .Release.Namespace) (not (lookup "v1" "Namespace" "" $configNamespace)) -}}
{{- fail (printf "modules.config.namespace %q does not exist. Koperator never creates namespaces: create it, then install again" $configNamespace) -}}
{{- end -}}
{{- end -}}
{{- if .Values.keda.enabled -}}
{{- $crd := lookup "apiextensions.k8s.io/v1" "CustomResourceDefinition" "" "scaledobjects.keda.sh" -}}
{{- if $crd -}}
{{- $annotations := $crd.metadata.annotations | default dict -}}
{{- if not (and (eq (index $annotations "meta.helm.sh/release-name" | default "") $.Release.Name) (eq (index $annotations "meta.helm.sh/release-namespace" | default "") $.Release.Namespace)) -}}
{{- fail (printf "keda.enabled: the scaledobjects.keda.sh CRD already exists and belongs to release %q in namespace %q, not to this one. Koperator never installs over an existing KEDA: set keda.enabled=false to use it. If it was left by an uninstalled koperator (the chart keeps the KEDA CRDs), install with that release name and namespace instead" (index $annotations "meta.helm.sh/release-name" | default "none") (index $annotations "meta.helm.sh/release-namespace" | default "none")) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /* The config CRDs another Helm release or kubectl put in the cluster, as {name: owner}: this release
       leaves them alone. lookup returns nothing under helm template, so there every CRD is this release's. */ -}}
{{- define "koperator.foreignConfigCRDs" -}}
{{- $foreign := dict -}}
{{- range $path, $_ := .Files.Glob "crd-manifests/*.yaml" -}}
{{- $name := ($.Files.Get $path | fromYaml).metadata.name -}}
{{- $existing := lookup "apiextensions.k8s.io/v1" "CustomResourceDefinition" "" $name -}}
{{- if $existing -}}
{{- $annotations := $existing.metadata.annotations | default dict -}}
{{- $release := index $annotations "meta.helm.sh/release-name" | default "" -}}
{{- $releaseNamespace := index $annotations "meta.helm.sh/release-namespace" | default "" -}}
{{- if not (and (eq $release $.Release.Name) (eq $releaseNamespace $.Release.Namespace)) -}}
{{- $_ := set $foreign $name (ternary (printf "%s/%s" $releaseNamespace $release) "no Helm release" (ne $release "")) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- toJson $foreign -}}
{{- end -}}

{{- define "koperator.configNamespace" -}}
{{- .Values.modules.config.namespace | default .Release.Namespace -}}
{{- end -}}

{{- /* The plurals of the config CRDs this chart ships: the config module's Role names exactly these. */ -}}
{{- define "koperator.configPlurals" -}}
{{- $plurals := list -}}
{{- range $path, $_ := .Files.Glob "crd-manifests/*.yaml" -}}
{{- $plurals = append $plurals (($.Files.Get $path | fromYaml).spec.names.plural) -}}
{{- end -}}
{{- $plurals | sortAlpha | toJson -}}
{{- end -}}
