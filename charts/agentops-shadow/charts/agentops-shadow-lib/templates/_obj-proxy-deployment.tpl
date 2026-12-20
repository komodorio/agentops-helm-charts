{{- define "agentops-shadow.obj.proxy-deployment" -}}
{{- if .Values.shadow.enabled }}
{{- $p := .Values.shadow.proxy }}
{{- if and $p.pdb.enabled (lt (int $p.replicas) 2) }}
{{- fail "shadow.proxy.replicas must be at least 2 while shadow.proxy.pdb.enabled is true: one replica under the PDB blocks every node drain" }}
{{- end }}
{{- $pullSecrets := .Values.imagePullSecrets | default (.Values.global).imagePullSecrets }}
{{- range $ns := (include "agentops-shadow.namespaces" . | fromJsonArray) }}
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ $p.service.name }}
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.proxyLabels" $ | nindent 4 }}
spec:
  {{- if $p.autoscaling.enabled }}
  {{- /* No replicas field: the HPA owns the count, and a fixed value here would reset it on every upgrade. */}}
  {{- else }}
  replicas: {{ $p.replicas }}
  {{- end }}
  selector:
    matchLabels:
      {{- toYaml $p.podLabels | nindent 6 }}
  template:
    metadata:
      labels:
        {{- include "agentops-shadow.proxyLabels" $ | nindent 8 }}
    spec:
      serviceAccountName: {{ $p.service.name }}
      {{- with $pullSecrets }}
      imagePullSecrets:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      securityContext:
        runAsNonRoot: true
        runAsUser: 10001
        runAsGroup: 10001
        fsGroup: 10001
        seccompProfile: {type: RuntimeDefault}
      containers:
        - name: proxy
          image: {{ include "agentops-shadow.proxyImage" $ | quote }}
          imagePullPolicy: {{ $p.image.pullPolicy }}
          ports:
            - {name: proxy, containerPort: {{ include "agentops-shadow.proxyContainerPort" . }}, protocol: TCP}
            - {name: health, containerPort: 8081, protocol: TCP}
          env:
            - name: SHADOW_PROXY_CONTROL_PLANE_URL
              value: {{ include "agentops-shadow.controlPlaneUrl" $ | quote }}
            - name: SHADOW_PROXY_API_KEY_FILE
              value: /var/run/shadow-proxy/api-key
            - name: SHADOW_PROXY_NAMESPACE
              value: {{ $ns | quote }}
            - name: SHADOW_PROXY_CA_SECRET
              value: {{ $p.caSecret | quote }}
            - name: SHADOW_PROXY_CA_BUNDLE_SECRET
              value: {{ $.Values.shadow.podCaSecret | quote }}
            - name: SHADOW_PROXY_SHADOW_POD_SELECTOR
              value: {{ printf "%s=%s" $.Values.shadow.podLabel.key $.Values.shadow.podLabel.value | quote }}
            {{- if $p.upstreamCa.existingSecret }}
            - name: SHADOW_PROXY_UPSTREAM_CA
              value: /upstream-ca/ca.crt
            {{- end }}
            {{- with $p.hosts.model }}
            - name: SHADOW_PROXY_MODEL_HOSTS
              value: {{ join "," . | quote }}
            {{- end }}
            - name: SHADOW_PROXY_READ_ONLY_HOSTS
              value: {{ join "," $p.hosts.readOnly | quote }}
            - name: SHADOW_PROXY_GITHUB_HOSTS
              value: {{ join "," $p.hosts.github | quote }}
            - name: SHADOW_PROXY_PROTOCOL_HOSTS
              value: {{ include "agentops-shadow.protocolHosts" $p.hosts.protocols | quote }}
            {{- $cpUrl := include "agentops-shadow.controlPlaneUrl" $ }}
            {{- if and (regexMatch "^https?://([^/:@.]+|[^/:@]+\\.svc(\\.cluster\\.local)?)(:[0-9]+)?(/.*)?$" $cpUrl) (not $p.hosts.controlPlaneAliases) (not $p.hosts.controlPlaneHasNoPublicHost) }}
            {{- fail (printf "controlPlane.url %q is an in-cluster name, but the shadow proxy can reach the internet: list the control plane's public host in shadow.proxy.hosts.controlPlaneAliases, or set shadow.proxy.hosts.controlPlaneHasNoPublicHost=true if it has none" $cpUrl) }}
            {{- end }}
            {{- include "agentops-shadow.controlPlaneBypass" $ }}
            - name: SHADOW_PROXY_CONTROL_PLANE_ALIASES
              value: {{ join "," $p.hosts.controlPlaneAliases | quote }}
            - name: SHADOW_PROXY_KUBE_ENDPOINTS
              value: {{ join "," $p.kubeEndpoints | quote }}
            - name: SHADOW_PROXY_ALLOWED_PRIVATE_CIDRS
              value: {{ join "," $p.allowedPrivateCidrs | quote }}
            - name: SHADOW_PROXY_READ_RATE_PER_SECOND
              value: {{ $p.readBudget.ratePerSecond | quote }}
            - name: SHADOW_PROXY_READ_BURST
              value: {{ $p.readBudget.burst | quote }}
            - name: SHADOW_PROXY_READ_BUDGET_FLOOR
              value: {{ $p.readBudget.floor | quote }}
            - name: SHADOW_PROXY_READ_BUDGET_MAX_PAUSE_SECONDS
              value: {{ $p.readBudget.maxPauseSeconds | quote }}
            - name: SHADOW_PROXY_REPLY_TIMEOUT_SECONDS
              value: {{ $p.replyTimeoutSeconds | quote }}
          readinessProbe:
            httpGet: {path: /healthz, port: health}
            periodSeconds: 5
          livenessProbe:
            tcpSocket: {port: health}
            periodSeconds: 10
            failureThreshold: 6
          resources:
            {{- toYaml $p.resources | nindent 12 }}
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities: {drop: [ALL]}
          volumeMounts:
            - {name: tmp, mountPath: /tmp}
            # No subPath: a subPath mount never sees a rotated Secret.
            - {name: api-key, mountPath: /var/run/shadow-proxy, readOnly: true}
            {{- if $p.upstreamCa.existingSecret }}
            - {name: upstream-ca, mountPath: /upstream-ca, readOnly: true}
            {{- end }}
      volumes:
        - name: tmp
          emptyDir: {sizeLimit: 256Mi}
        # Optional: the proxy starts before the first shadow agent's key arrives and rereads the file.
        - name: api-key
          secret:
            secretName: {{ $p.apiKey.existingSecret }}
            items: [{key: {{ $p.apiKey.key }}, path: api-key}]
            optional: true
        {{- if $p.upstreamCa.existingSecret }}
        - name: upstream-ca
          secret:
            secretName: {{ $p.upstreamCa.existingSecret }}
            items: [{key: {{ $p.upstreamCa.key }}, path: ca.crt}]
        {{- end }}
---
apiVersion: v1
kind: Service
metadata:
  name: {{ $p.service.name }}
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.proxyLabels" $ | nindent 4 }}
spec:
  selector:
    {{- toYaml $p.podLabels | nindent 4 }}
  ports:
    - {name: proxy, port: {{ $p.service.port }}, targetPort: proxy, protocol: TCP}
{{- if $p.autoscaling.enabled }}
---
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: {{ $p.service.name }}
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.proxyLabels" $ | nindent 4 }}
spec:
  scaleTargetRef: {apiVersion: apps/v1, kind: Deployment, name: {{ $p.service.name }}}
  minReplicas: {{ $p.replicas }}
  maxReplicas: {{ max (int $p.replicas) (int $p.autoscaling.maxReplicas) }}
  metrics:
    - type: Resource
      resource:
        name: cpu
        target: {type: Utilization, averageUtilization: {{ $p.autoscaling.targetCPUUtilizationPercentage }}}
{{- end }}
{{- if $p.pdb.enabled }}
---
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: {{ $p.service.name }}
  namespace: {{ $ns }}
  labels:
    {{- include "agentops-shadow.proxyLabels" $ | nindent 4 }}
spec:
  minAvailable: {{ $p.pdb.minAvailable }}
  selector:
    matchLabels:
      {{- toYaml $p.podLabels | nindent 6 }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
