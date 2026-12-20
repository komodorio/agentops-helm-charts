{{- define "agentops-shadow.labels" -}}
app.kubernetes.io/part-of: agentops-shadow
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version | replace "+" "_" }}
{{- end }}

{{- define "agentops-shadow.controlPlaneUrl" -}}
{{ tpl .Values.controlPlane.url . | trimSuffix "/" }}
{{- end }}

{{- /* The install key is sent on this URL: https, or http only to loopback or an allowed in-cluster Service. */ -}}
{{- define "agentops-shadow.requireSafeControlPlaneUrl" -}}
{{- $url := tpl (required "controlPlane.url is required, for example https://kaop.komodor.com" .Values.controlPlane.url) . -}}
{{- $inCluster := and (.Values.controlPlane).allowInClusterHttp (regexMatch "^http://[a-z0-9]([-a-z0-9]*[a-z0-9])?\\.[a-z0-9]([-a-z0-9]*[a-z0-9])?\\.svc(\\.cluster\\.local)?(:[0-9]+)?(/.*)?$" $url) -}}
{{- if not (or (hasPrefix "https://" $url) $inCluster (regexMatch "^http://(localhost|127\\.[0-9.]+|\\[::1\\])(:[0-9]+)?(/.*)?$" $url)) -}}
{{- fail (printf "controlPlane.url %q must be https:// (http:// only to a loopback host, or to <service>.<namespace>.svc with controlPlane.allowInClusterHttp): the install key is sent on it" $url) -}}
{{- end -}}
{{- end }}

{{- define "agentops-shadow.namespaces" -}}
{{- $ns := .Values.shadow.namespaces | default .Values.namespaces }}
{{- if has "*" $ns }}{{ fail "shadow.namespaces is required when namespaces is [\"*\"]: name the namespaces shadow pods run in" }}{{ end }}
{{- if not $ns }}{{ fail "shadow.namespaces or namespaces must name at least one namespace" }}{{ end }}
{{- toJson $ns }}
{{- end }}

{{- define "agentops-shadow.readOnlyConfig" -}}
{{- $s := .ctx.Values.shadow }}
{{- dict
  "readOnly" true
  "probes" (list (dict "name" "kube_write" "kind" "kube_write") (dict "name" "cloud_identity" "kind" "cloud_identity"))
  "timeoutSeconds" $s.probe.timeoutSeconds
  "namespace" .ns
  "canaryConfigMap" "agentops-shadow-canary"
  "reportUrl" (printf "%s%s" (include "agentops-shadow.controlPlaneUrl" .ctx) $s.probe.reportPath)
  "statusFile" "/proof/status.json"
  "intervalSeconds" $s.probe.intervalSeconds
  "cycleTimeoutSeconds" $s.probe.cycleTimeoutSeconds
  | toJson }}
{{- end }}

{{- define "agentops-shadow.config" -}}
{{- $s := .ctx.Values.shadow }}
{{- $ctx := .ctx }}
{{- $probes := list }}
{{- $seen := dict }}
{{- range $s.probe.targets }}{{ if hasKey $seen .name }}{{ fail (printf "shadow.probe.targets has two probes named %s" .name) }}{{ end }}{{ $_ := set $seen .name true }}{{ $probes = append $probes (pick . "name" "kind" "host" "port" "optional" "group") }}{{ end }}
{{- $cp := urlParse (include "agentops-shadow.controlPlaneUrl" $ctx) }}
{{- if not $cp.hostname }}{{ fail (printf "controlPlane.url %q has no host: give it a scheme, for example https://agentops.example" (include "agentops-shadow.controlPlaneUrl" $ctx)) }}{{ end }}
{{- $cpPort := ternary 443 80 (eq $cp.scheme "https") }}
{{- with regexFind ":[0-9]+$" $cp.host }}{{ $cpPort = (trimPrefix ":" . | int) }}{{ end }}
{{- if hasKey $seen "control_plane_direct" }}{{ fail "shadow.probe.targets must not name a probe control_plane_direct: the chart adds it" }}{{ end }}
{{- $probes = append $probes (dict "name" "control_plane_direct" "kind" "tcp" "host" $cp.hostname "port" $cpPort) }}
{{- dict
  "probes" $probes
  "timeoutSeconds" $s.probe.timeoutSeconds
  "namespace" .ns
  "canaryConfigMap" "agentops-shadow-canary"
  "controlConfigMap" "agentops-shadow-positive-control"
  "controlMaxAgeSeconds" $s.probe.controlMaxAgeSeconds
  "proxyUrl" (printf "http://%s.%s.svc:%v" $s.proxy.service.name .ns $s.proxy.service.port)
  "controlPlaneHosts" (prepend (without ($s.proxy.hosts.controlPlaneAliases | default list) "") $cp.hostname | uniq)
  "proxyProbeUrl" ($s.probe.proxyProbeUrl | default (printf "%s/health" (include "agentops-shadow.controlPlaneUrl" $ctx)))
  "caFile" "/etc/shadow-ca/ca.crt"
  "reportUrl" (printf "%s%s" (include "agentops-shadow.controlPlaneUrl" $ctx) $s.probe.reportPath)
  "statusFile" "/proof/status.json"
  "intervalSeconds" $s.probe.intervalSeconds
  "cycleTimeoutSeconds" $s.probe.cycleTimeoutSeconds
  "controlIntervalSeconds" $s.probe.controlIntervalSeconds
  | toJson }}
{{- end }}
