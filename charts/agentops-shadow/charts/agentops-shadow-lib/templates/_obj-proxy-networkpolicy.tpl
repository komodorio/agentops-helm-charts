{{- define "agentops-shadow.obj.proxy-networkpolicy" -}}
{{- if .Values.shadow.enabled }}
{{- $p := .Values.shadow.proxy }}
{{- $net := .Values.shadow.network }}
{{- range $ns := (include "agentops-shadow.namespaces" . | fromJsonArray) }}
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: {{ $p.service.name }}
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.proxyLabels" $ | nindent 4 }}
spec:
  podSelector:
    matchLabels:
      {{- toYaml $p.podLabels | nindent 6 }}
  policyTypes: [Ingress, Egress]
  ingress:
    - from:
        - podSelector:
            matchLabels:
              {{ $.Values.shadow.podLabel.key }}: {{ $.Values.shadow.podLabel.value | quote }}
      ports:
        - {protocol: TCP, port: {{ include "agentops-shadow.proxyContainerPort" $ }}}
  egress:
    - to:
        - namespaceSelector:
            matchLabels:
              kubernetes.io/metadata.name: {{ $net.dns.namespace }}
          podSelector:
            matchLabels:
              {{- toYaml $net.dns.podLabels | nindent 14 }}
      ports:
        - {protocol: UDP, port: 53}
        - {protocol: TCP, port: 53}
    {{- if not $net.kubeApi.cidrs }}{{ fail "shadow.network.kubeApi.cidrs is required: the proxy reads pods and its CA Secrets" }}{{ end }}
    - to:
        {{- range $net.kubeApi.cidrs }}
        - ipBlock: {cidr: {{ . | quote }}}
        {{- end }}
      ports:
        {{- range $net.kubeApi.ports }}
        - {protocol: TCP, port: {{ . }}}
        {{- end }}
    {{- with $p.network.controlPlane }}
    - to:
        {{- toYaml . | nindent 8 }}
      ports:
        - {protocol: TCP, port: {{ $p.network.controlPlanePort }}}
    {{- end }}
    - to:
        - ipBlock:
            cidr: 0.0.0.0/0
            except:
              {{- toYaml $p.network.privateRanges | nindent 14 }}
        - ipBlock:
            cidr: ::/0
            except:
              {{- toYaml $p.network.privateRangesV6 | nindent 14 }}
      ports:
        - {protocol: TCP, port: 80}
        - {protocol: TCP, port: 443}
    {{- range $p.network.extraEgress }}
    {{- if or (not .ports) (has .cidr (list "0.0.0.0/0" "::/0")) }}{{ fail "shadow.proxy.network.extraEgress entries need a specific cidr and a non-empty ports list" }}{{ end }}
    {{- include "agentops-shadow.narrowCidr" (list .cidr "shadow.proxy.network.extraEgress" $) }}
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
