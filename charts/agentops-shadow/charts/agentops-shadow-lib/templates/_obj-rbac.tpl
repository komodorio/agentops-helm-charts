{{- define "agentops-shadow.obj.rbac" -}}
{{- if .Values.shadow.enabled }}
{{- range $ns := (include "agentops-shadow.namespaces" . | fromJsonArray) }}
---
apiVersion: v1
kind: ServiceAccount
metadata:
  name: {{ $.Values.shadow.serviceAccounts.shadow }}
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.labels" $ | nindent 4 }}
    kaop.komodor.com/agent-usable: "true"
    agentops.komodor.io/agent-usable: "true"
automountServiceAccountToken: false
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: agentops-shadow-proof-read
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.labels" $ | nindent 4 }}
rules:
  - apiGroups: [""]
    resources: [configmaps]
    resourceNames: [agentops-shadow-positive-control]
    verbs: [get]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: agentops-shadow-proof-read
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.labels" $ | nindent 4 }}
roleRef: {apiGroup: rbac.authorization.k8s.io, kind: Role, name: agentops-shadow-proof-read}
subjects:
  - {kind: ServiceAccount, name: {{ $.Values.shadow.serviceAccounts.shadow }}, namespace: {{ $ns }}}
---
apiVersion: v1
kind: ServiceAccount
metadata:
  name: {{ $.Values.shadow.serviceAccounts.control }}
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.labels" $ | nindent 4 }}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: agentops-shadow-control
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.labels" $ | nindent 4 }}
rules:
  - apiGroups: [""]
    resources: [configmaps]
    resourceNames: [agentops-shadow-canary, agentops-shadow-positive-control]
    verbs: [get, patch]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: agentops-shadow-control
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.labels" $ | nindent 4 }}
roleRef: {apiGroup: rbac.authorization.k8s.io, kind: Role, name: agentops-shadow-control}
subjects:
  - {kind: ServiceAccount, name: {{ $.Values.shadow.serviceAccounts.control }}, namespace: {{ $ns }}}
{{- end }}
{{- end }}
{{- end }}
