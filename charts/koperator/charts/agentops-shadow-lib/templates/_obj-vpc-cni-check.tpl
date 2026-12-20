{{- define "agentops-shadow.obj.vpc-cni-check" -}}
{{- if and .Values.shadow.enabled (ne .Values.shadow.vpcCni.check "off") }}
{{- $hook := dict "helm.sh/hook" "pre-install,pre-upgrade" "helm.sh/hook-delete-policy" "before-hook-creation,hook-succeeded" }}
apiVersion: v1
kind: ServiceAccount
metadata:
  name: agentops-shadow-vpc-cni-check
  namespace: {{ .Release.Namespace }}
  annotations:
    {{- toYaml (merge (dict "helm.sh/hook-weight" "-10") $hook) | nindent 4 }}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: agentops-shadow-vpc-cni-check
  annotations:
    {{- toYaml (merge (dict "helm.sh/hook-weight" "-10") $hook) | nindent 4 }}
rules:
  - apiGroups: [apps]
    resources: [daemonsets]
    resourceNames: [aws-node]
    verbs: [get]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: agentops-shadow-vpc-cni-check
  annotations:
    {{- toYaml (merge (dict "helm.sh/hook-weight" "-10") $hook) | nindent 4 }}
roleRef: {apiGroup: rbac.authorization.k8s.io, kind: ClusterRole, name: agentops-shadow-vpc-cni-check}
subjects:
  - {kind: ServiceAccount, name: agentops-shadow-vpc-cni-check, namespace: {{ .Release.Namespace }}}
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: agentops-shadow-vpc-cni-check
  namespace: {{ .Release.Namespace }}
  annotations:
    {{- toYaml (merge (dict "helm.sh/hook-weight" "-10") $hook) | nindent 4 }}
data:
  vpc_cni_check: |
    {{- include "agentops-shadow.file.vpc-cni-check" . | nindent 4 }}
---
apiVersion: batch/v1
kind: Job
metadata:
  name: agentops-shadow-vpc-cni-check
  namespace: {{ .Release.Namespace }}
  annotations:
    {{- toYaml (merge (dict "helm.sh/hook-weight" "0") $hook) | nindent 4 }}
spec:
  backoffLimit: 0
  ttlSecondsAfterFinished: 600
  template:
    spec:
      restartPolicy: Never
      serviceAccountName: agentops-shadow-vpc-cni-check
      securityContext:
        runAsNonRoot: true
        runAsUser: 65532
        seccompProfile: {type: RuntimeDefault}
      containers:
        - name: check
          image: {{ .Values.shadow.probe.image | quote }}
          command: [python, /check/vpc_cni_check, {{ .Values.shadow.vpcCni.check | quote }}]
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities: {drop: [ALL]}
          volumeMounts:
            - {name: check, mountPath: /check, readOnly: true}
      volumes:
        - name: check
          configMap:
            name: agentops-shadow-vpc-cni-check
{{- end }}
{{- end }}
