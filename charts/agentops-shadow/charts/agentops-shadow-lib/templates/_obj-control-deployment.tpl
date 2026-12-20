{{- define "agentops-shadow.obj.control-deployment" -}}
{{- if .Values.shadow.enabled }}
{{- range $ns := (include "agentops-shadow.namespaces" . | fromJsonArray) }}
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: agentops-shadow-positive-control
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.labels" $ | nindent 4 }}
    app.kubernetes.io/name: agentops-shadow-positive-control
spec:
  replicas: 1
  selector:
    matchLabels:
      app.kubernetes.io/name: agentops-shadow-positive-control
  template:
    metadata:
      labels:
        app.kubernetes.io/name: agentops-shadow-positive-control
    spec:
      serviceAccountName: {{ $.Values.shadow.serviceAccounts.control }}
      securityContext:
        runAsNonRoot: true
        runAsUser: 65532
        seccompProfile: {type: RuntimeDefault}
      containers:
        - name: control
          image: {{ $.Values.shadow.probe.image | quote }}
          command: [python, /probe/probe, --mode, control]
          resources:
            {{- toYaml $.Values.shadow.probe.resources | nindent 12 }}
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities: {drop: [ALL]}
          volumeMounts:
            - {name: probe-code, mountPath: /probe, readOnly: true}
            - {name: probe-config, mountPath: /etc/shadow-probe, readOnly: true}
      volumes:
        - name: probe-code
          configMap:
            name: agentops-shadow-probe
            items: [{key: probe, path: probe}]
        - name: probe-config
          configMap:
            name: agentops-shadow-probe
            items: [{key: config.json, path: config.json}]
{{- end }}
{{- end }}
{{- end }}
