{{- /* The rules each module needs in the namespaces it reaches, the same in a Role (namespaces mode) and in
       the cluster-wide ClusterRole. A module that is off adds none (operator D-56). */ -}}
{{- define "koperator.workloadsRules" -}}
- apiGroups: ["apps"]
  resources: ["deployments"]
  verbs: ["get", "list", "watch", "create", "update", "patch", "delete"]
# Secrets include Helm release Secrets, relabelled on adoption. Koperator watches Secrets and
# ServiceAccounts it did not create as metadata only.
- apiGroups: [""]
  resources: ["services", "configmaps", "secrets", "serviceaccounts"]
  verbs: ["get", "list", "watch", "create", "update", "patch", "delete"]
- apiGroups: ["keda.sh"]
  resources: ["scaledobjects", "triggerauthentications"]
  verbs: ["get", "list", "watch", "create", "update", "patch", "delete"]
- apiGroups: ["", "events.k8s.io"]
  resources: ["events"]
  verbs: ["create", "patch"]
# The status pass: rollout progress, failure reasons and their log tail, quota headroom.
# The log tail is redacted and truncated before it leaves the cluster.
- apiGroups: ["apps"]
  resources: ["replicasets"]
  verbs: ["get", "list", "watch"]
- apiGroups: [""]
  resources: ["resourcequotas", "pods"]
  verbs: ["get", "list", "watch"]
- apiGroups: [""]
  resources: ["pods/log"]
  verbs: ["get"]
- apiGroups: [""]
  resources: ["events"]
  verbs: ["list", "watch"]
{{- end -}}

{{- /* With the workloads module on, its rules already read and patch Deployments and ScaledObjects. */ -}}
{{- define "koperator.autoscalingRules" -}}
{{- if not .Values.modules.workloads.enabled }}
# patch writes the autoscaler-state annotation; RBAC cannot narrow it to one annotation.
- apiGroups: ["apps"]
  resources: ["deployments"]
  verbs: ["get", "list", "watch", "patch"]
# Another scaler that targets a Deployment, so koperator leaves it alone. Harmless where KEDA is not installed.
- apiGroups: ["keda.sh"]
  resources: ["scaledobjects"]
  verbs: ["list", "watch"]
# An Event on an opted-in Deployment whose opt-in labels conflict, so koperator does not scale it.
- apiGroups: ["", "events.k8s.io"]
  resources: ["events"]
  verbs: ["create", "patch"]
{{- end }}
# Replicas are written through the scale subresource, under the autoscaler's own field manager.
- apiGroups: ["apps"]
  resources: ["deployments/scale"]
  verbs: ["get", "update"]
- apiGroups: ["autoscaling"]
  resources: ["horizontalpodautoscalers"]
  verbs: ["list", "watch"]
{{- end -}}
