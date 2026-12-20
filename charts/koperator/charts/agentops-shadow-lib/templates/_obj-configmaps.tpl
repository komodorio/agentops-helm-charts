{{- define "agentops-shadow.obj.configmaps" -}}
{{- if .Values.shadow.enabled }}
{{- range $ns := (include "agentops-shadow.namespaces" . | fromJsonArray) }}
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: agentops-shadow-probe
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.labels" $ | nindent 4 }}
data:
  probe: |
    {{- include "agentops-shadow.file.probe" $ | nindent 4 }}
  config.json: {{ include "agentops-shadow.config" (dict "ctx" $ "ns" $ns) | quote }}
  config-readonly.json: {{ include "agentops-shadow.readOnlyConfig" (dict "ctx" $ "ns" $ns) | quote }}
  {{- if $.Values.shadow.reject.enabled }}
  reject.sh: |
    {{- include "agentops-shadow.rejectScript" $ | nindent 4 }}
  {{- end }}
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: agentops-shadow-canary
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.labels" $ | nindent 4 }}
data: {}
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: agentops-shadow-positive-control
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.labels" $ | nindent 4 }}
data: {}
{{- end }}
{{- end }}
{{- end }}
