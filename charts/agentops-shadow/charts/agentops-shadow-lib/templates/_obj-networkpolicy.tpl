{{- define "agentops-shadow.obj.networkpolicy" -}}
{{- if .Values.shadow.enabled }}
{{- if semverCompare "<1.29.0-0" .Capabilities.KubeVersion.Version }}{{ fail "shadow.enabled needs Kubernetes 1.29 or later (native sidecar containers)" }}{{ end }}
{{- range $ns := (include "agentops-shadow.namespaces" . | fromJsonArray) }}
---
{{- $key := $.Values.shadow.podLabel.key }}
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: agentops-shadow-egress
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.labels" $ | nindent 4 }}
spec:
  podSelector:
    matchLabels:
      {{ $key }}: {{ $.Values.shadow.podLabel.value | quote }}
  policyTypes: [Egress]
  egress:
    - to:
        - podSelector:
            matchLabels:
              {{- toYaml $.Values.shadow.proxy.podLabels | nindent 14 }}
      ports:
        - {protocol: TCP, port: {{ include "agentops-shadow.proxyContainerPort" $ }}}
    {{- with $.Values.shadow.network.litellm }}
    {{- if .enabled }}
    - to:
        - namespaceSelector:
            matchLabels:
              kubernetes.io/metadata.name: {{ .namespace | default $.Release.Namespace }}
          podSelector:
            matchLabels:
              {{- toYaml .podLabels | nindent 14 }}
      ports:
        - {protocol: TCP, port: {{ .port }}}
    {{- end }}
    {{- end }}
    - to:
        - namespaceSelector:
            matchLabels:
              kubernetes.io/metadata.name: {{ $.Values.shadow.network.dns.namespace }}
          podSelector:
            matchLabels:
              {{- toYaml $.Values.shadow.network.dns.podLabels | nindent 14 }}
      ports:
        - {protocol: UDP, port: 53}
        - {protocol: TCP, port: 53}
    {{- if not $.Values.shadow.network.kubeApi.ports }}{{ fail "kubeApi.ports must not be empty: an empty ports list allows every port" }}{{ end }}
    - to:
        {{- if not $.Values.shadow.network.kubeApi.cidrs }}{{ fail "kubeApi.cidrs is required: an empty list would render a rule that allows every destination" }}{{ end }}
        {{- range $.Values.shadow.network.kubeApi.cidrs }}
        {{- if has . (list "0.0.0.0/0" "::/0") }}{{ fail "kubeApi.cidrs must not be an open range" }}{{ end }}
        {{- include "agentops-shadow.narrowCidr" (list . "shadow.network.kubeApi.cidrs" $) }}
        - ipBlock: {cidr: {{ . | quote }}}
        {{- end }}
      ports:
        {{- range $.Values.shadow.network.kubeApi.ports }}
        - {protocol: TCP, port: {{ . }}}
        {{- end }}
    {{- range $.Values.shadow.network.extraEgress }}
    {{- if or (not .ports) (has .cidr (list "0.0.0.0/0" "::/0")) }}{{ fail "extraEgress entries need a specific cidr and a non-empty ports list" }}{{ end }}
    {{- include "agentops-shadow.narrowCidr" (list .cidr "shadow.network.extraEgress" $) }}
    - to:
        - ipBlock: {cidr: {{ .cidr | quote }}}
      ports:
        {{- range .ports }}
        - {protocol: TCP, port: {{ . }}}
        {{- end }}
    {{- end }}
{{- end }}
{{- end }}
{{- end }}
