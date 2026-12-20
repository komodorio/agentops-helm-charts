{{- define "agent-base.shadow.unguarded" -}}
{{- if or (.Values.shadow).unguardedEgressAccepted (.Values.shadow).declaredReadOnly -}}true{{- end -}}
{{- end }}

{{- define "agent-base.shadow.enforced" -}}
{{- if and (.Values.shadow).enabled (not (include "agent-base.shadow.unguarded" .)) -}}true{{- end -}}
{{- end }}

{{- /* The label under its key and under that key's twin on the other prefix: the shadow chart's network
       policies select the agentops.komodor.io/ key, and its admission policy accepts either. */}}
{{- define "agent-base.shadow.labels" -}}
{{- $key := .Values.shadow.podLabel.key }}
{{ $key }}: {{ .Values.shadow.podLabel.value | quote }}
{{- range $from, $to := dict "agentops.komodor.io/" "kaop.komodor.com/" "kaop.komodor.com/" "agentops.komodor.io/" }}
{{- if hasPrefix $from $key }}
{{ print $to (trimPrefix $from $key) }}: {{ $.Values.shadow.podLabel.value | quote }}
{{- end }}
{{- end }}
{{- end }}

{{- define "agent-base.shadow.securityContext" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
runAsNonRoot: true
runAsUser: 65532
capabilities:
  drop: [ALL]
seccompProfile:
  type: RuntimeDefault
{{- end }}

{{- define "agent-base.shadow.env" -}}
- name: SHADOW_AGENT_ID
  value: {{ .Values.agent.agentId | quote }}
- name: SHADOW_DEPLOY_KIND
  value: {{ .Values.shadow.deployKind | quote }}
- name: POD_NAME
  valueFrom:
    fieldRef:
      fieldPath: metadata.name
- name: POD_UID
  valueFrom:
    fieldRef:
      fieldPath: metadata.uid
- name: SHADOW_REPORT_TOKEN
  valueFrom:
    secretKeyRef:
      name: {{ include "agent-base.workerTokenSecretName" . }}
      key: {{ .Values.controlplane.workerToken.key | default "token" }}
{{- end }}

{{- define "agent-base.shadow.probeMounts" -}}
- {name: probe-code, mountPath: /probe, readOnly: true}
- {name: probe-config, mountPath: /etc/shadow-probe, readOnly: true}
- {name: shadow-ca, mountPath: /etc/shadow-ca, readOnly: true}
- {name: shadow-proof, mountPath: /proof}
- {name: shadow-kube-token, mountPath: /var/run/secrets/kubernetes.io/serviceaccount, readOnly: true}
{{- end }}

{{- define "agent-base.shadow.rejectEnabled" -}}
{{- if (.Values.shadow.reject).enabled -}}
{{- if not .Values.shadow.reject.image }}{{ fail "shadow.reject.image is required when shadow.reject.enabled: set it to the image the koperator chart pins in shadow.reject.image" }}{{ end -}}
{{- if not (regexMatch `^[^@:/\s]+(:[0-9]+)?(/[^@:/\s]+)+@sha256:[0-9a-f]{64}$` .Values.shadow.reject.image) }}{{ fail "shadow.reject.image must be repo@sha256:<64 hex> (no tag): admission compares the string and koperator pins every init image to a digest" }}{{ end -}}
true
{{- end -}}
{{- end }}

{{- define "agent-base.shadow.initContainers" -}}
{{- if semverCompare "<1.29.0-0" .Capabilities.KubeVersion.Version }}{{ fail "shadow.enabled needs Kubernetes 1.29 or later (native sidecar containers)" }}{{ end }}
{{- if include "agent-base.shadow.rejectEnabled" . }}
- name: shadow-network-reject
  image: {{ .Values.shadow.reject.image | quote }}
  command: [sh, /probe/reject.sh]
  resources:
    {{- toYaml .Values.shadow.probe.resources | nindent 4 }}
  securityContext:
    allowPrivilegeEscalation: false
    readOnlyRootFilesystem: true
    runAsNonRoot: false
    runAsUser: 0
    capabilities:
      drop: [ALL]
      add: [NET_ADMIN]
    seccompProfile:
      type: RuntimeDefault
  env:
    - {name: XTABLES_LOCKFILE, value: /tmp/xtables.lock}
  volumeMounts:
    - {name: probe-code, mountPath: /probe, readOnly: true}
    - {name: shadow-reject-tmp, mountPath: /tmp}
{{- end }}
- name: shadow-network-proof
  image: {{ .Values.shadow.probe.image | quote }}
  command: [python, /probe/probe, --mode, init]
  env:
    {{- include "agent-base.shadow.env" . | nindent 4 }}
  resources:
    {{- toYaml .Values.shadow.probe.resources | nindent 4 }}
  securityContext:
    {{- include "agent-base.shadow.securityContext" . | nindent 4 }}
  volumeMounts:
    {{- include "agent-base.shadow.probeMounts" . | nindent 4 }}
- name: shadow-network-watch
  image: {{ .Values.shadow.probe.image | quote }}
  restartPolicy: Always
  command: [python, /probe/probe, --mode, watch]
  env:
    {{- include "agent-base.shadow.env" . | nindent 4 }}
  readinessProbe:
    exec:
      command: [python, /probe/probe, --mode, ready]
    periodSeconds: 30
    timeoutSeconds: 5
    failureThreshold: 1
  livenessProbe:
    exec:
      command: [python, /probe/probe, --mode, live]
    initialDelaySeconds: 120
    periodSeconds: 60
    timeoutSeconds: 5
    failureThreshold: 3
    terminationGracePeriodSeconds: 5
  resources:
    {{- toYaml .Values.shadow.probe.resources | nindent 4 }}
  securityContext:
    {{- include "agent-base.shadow.securityContext" . | nindent 4 }}
  volumeMounts:
    {{- include "agent-base.shadow.probeMounts" . | nindent 4 }}
{{- include "agent-base.shadow.preloadInit" . }}
{{- end }}

{{- define "agent-base.shadow.volumes" -}}
- name: probe-code
  configMap:
    name: agentops-shadow-probe
    items:
      - {key: probe, path: probe}
      {{- if include "agent-base.shadow.rejectEnabled" . }}
      - {key: reject.sh, path: reject.sh}
      {{- end }}
- name: probe-config
  configMap:
    name: agentops-shadow-probe
    items: [{key: config.json, path: config.json}]
- name: shadow-ca
  secret:
    secretName: {{ .Values.shadow.caSecretName }}
    items: [{key: ca.crt, path: ca.crt}]
- name: shadow-proof
  emptyDir: {}
{{- if include "agent-base.shadow.rejectEnabled" . }}
- name: shadow-reject-tmp
  emptyDir: {}
{{- end }}
- name: shadow-kube-token
  projected:
    sources:
      - serviceAccountToken: {path: token, expirationSeconds: 3600}
      - configMap:
          name: kube-root-ca.crt
          items: [{key: ca.crt, path: ca.crt}]
{{- include "agent-base.shadow.proxyVolumes" . }}
{{- end }}

{{- define "agent-base.shadow.workerMounts" -}}
- {name: shadow-proof, mountPath: /proof, readOnly: true}
{{ include "agent-base.shadow.proxyMounts" . }}
{{- end }}

{{- define "agent-base.shadow.checkSecurityContexts" -}}
{{- $podKeys := list "runAsNonRoot" "runAsUser" "seccompProfile" }}
{{- range $k, $_ := (.Values.podSecurityContext | default dict) }}
{{- if not (has $k $podKeys) }}{{ fail (printf "podSecurityContext.%s is not allowed when shadow is enabled: the shadow admission policy admits only %s" $k (join ", " $podKeys)) }}{{ end }}
{{- end }}
{{- $keys := list "allowPrivilegeEscalation" "readOnlyRootFilesystem" "runAsNonRoot" "runAsUser" "capabilities" "seccompProfile" }}
{{- range $k, $_ := (.Values.securityContext | default dict) }}
{{- if not (has $k $keys) }}{{ fail (printf "securityContext.%s is not allowed when shadow is enabled: the shadow admission policy admits only %s" $k (join ", " $keys)) }}{{ end }}
{{- end }}
{{- range $k, $v := ((.Values.securityContext).capabilities | default dict) }}
{{- if not (or (eq $k "drop") (and (eq $k "add") (not $v))) }}{{ fail (printf "securityContext.capabilities.%s is not allowed when shadow is enabled: only drop, and an empty add" $k) }}{{ end }}
{{- end }}
{{- range $k, $_ := ((.Values.securityContext).seccompProfile | default dict) }}
{{- if ne $k "type" }}{{ fail (printf "securityContext.seccompProfile.%s is not allowed when shadow is enabled: only type" $k) }}{{ end }}
{{- end }}
{{- end }}

{{- define "agent-base.shadow.readOnlyProbe" -}}
{{- include "agent-base.shadow.unguarded" . -}}
{{- end }}

{{- define "agent-base.shadow.readOnlyInitContainers" -}}
{{- if semverCompare "<1.29.0-0" .Capabilities.KubeVersion.Version }}{{ fail "a declared read-only shadow copy needs Kubernetes 1.29 or later (native sidecar containers)" }}{{ end }}
- name: shadow-network-proof
  image: {{ .Values.shadow.probe.image | quote }}
  command: [python, /probe/probe, --mode, init]
  env:
    {{- include "agent-base.shadow.readOnlyEnv" . | nindent 4 }}
  resources:
    {{- toYaml .Values.shadow.probe.resources | nindent 4 }}
  securityContext:
    {{- include "agent-base.shadow.securityContext" . | nindent 4 }}
  volumeMounts:
    {{- include "agent-base.shadow.readOnlyProbeMounts" . | nindent 4 }}
- name: shadow-network-watch
  image: {{ .Values.shadow.probe.image | quote }}
  restartPolicy: Always
  command: [python, /probe/probe, --mode, watch]
  env:
    {{- include "agent-base.shadow.readOnlyEnv" . | nindent 4 }}
  readinessProbe:
    exec:
      command: [python, /probe/probe, --mode, ready]
    periodSeconds: 30
    timeoutSeconds: 5
    failureThreshold: 1
  livenessProbe:
    exec:
      command: [python, /probe/probe, --mode, live]
    initialDelaySeconds: 120
    periodSeconds: 60
    timeoutSeconds: 5
    failureThreshold: 3
    terminationGracePeriodSeconds: 5
  resources:
    {{- toYaml .Values.shadow.probe.resources | nindent 4 }}
  securityContext:
    {{- include "agent-base.shadow.securityContext" . | nindent 4 }}
  volumeMounts:
    {{- include "agent-base.shadow.readOnlyProbeMounts" . | nindent 4 }}
{{- end }}

{{- define "agent-base.shadow.readOnlyEnv" -}}
{{ include "agent-base.shadow.env" . }}
- name: POD_SERVICE_ACCOUNT
  valueFrom:
    fieldRef:
      fieldPath: spec.serviceAccountName
{{- end }}

{{- define "agent-base.shadow.readOnlyProbeMounts" -}}
- {name: probe-code, mountPath: /probe, readOnly: true}
- {name: probe-config, mountPath: /etc/shadow-probe, readOnly: true}
- {name: shadow-proof, mountPath: /proof}
{{- end }}

{{- define "agent-base.shadow.readOnlyVolumes" -}}
- name: probe-code
  configMap:
    name: agentops-shadow-probe
    items:
      - {key: probe, path: probe}
- name: probe-config
  configMap:
    name: agentops-shadow-probe
    items: [{key: config-readonly.json, path: config.json}]
- name: shadow-proof
  emptyDir: {}
{{- end }}
