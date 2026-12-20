{{- define "agentops-shadow.obj.proxy-rbac" -}}
{{- if .Values.shadow.enabled }}
{{- $p := .Values.shadow.proxy }}
{{- range $ns := (include "agentops-shadow.namespaces" . | fromJsonArray) }}
---
apiVersion: v1
kind: ServiceAccount
metadata:
  name: {{ $p.service.name }}
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.proxyLabels" $ | nindent 4 }}
---
{{- /* No data: the proxy fills both Secrets, and a manifest without data never overwrites them on upgrade. */}}
apiVersion: v1
kind: Secret
metadata:
  name: {{ $p.caSecret }}
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.proxyLabels" $ | nindent 4 }}
type: Opaque
---
apiVersion: v1
kind: Secret
metadata:
  name: {{ $.Values.shadow.podCaSecret }}
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.labels" $ | nindent 4 }}
    kaop.komodor.com/agent-usable: "true"
    agentops.komodor.io/agent-usable: "true"
type: Opaque
---
{{- /* Pods: map a source IP to a shadow pod and see when shadow pods restarted. Secrets: only the two CA objects. */}}
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: {{ $p.service.name }}
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.proxyLabels" $ | nindent 4 }}
rules:
  - apiGroups: [""]
    resources: [pods]
    verbs: [get, list]
  - apiGroups: [""]
    resources: [secrets]
    resourceNames: [{{ $p.caSecret }}, {{ $.Values.shadow.podCaSecret }}]
    verbs: [get, update]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: {{ $p.service.name }}
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.proxyLabels" $ | nindent 4 }}
roleRef: {apiGroup: rbac.authorization.k8s.io, kind: Role, name: {{ $p.service.name }}}
subjects:
  - {kind: ServiceAccount, name: {{ $p.service.name }}, namespace: {{ $ns }}}
{{- end }}
{{- end }}
{{- end }}
