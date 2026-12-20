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


{{- /* The harbor module (D-8): the adapter Job of each pass, created suspended and started with `patch` once its
       token Secret exists, deleted when the pass ends; the Job's pod and events say why it cannot start. Koperator
       never execs into a pod: the adapter's own ServiceAccount does (harbor-adapter.yaml). */ -}}
{{- define "koperator.harborRules" -}}
- apiGroups: ["batch"]
  resources: ["jobs"]
  verbs: ["get", "list", "watch", "create", "patch", "delete"]
{{- if not .Values.modules.workloads.enabled }}
# The adapter's token Secret, which its Job owns. The workloads module's rules already cover Secrets, pods and events.
- apiGroups: [""]
  resources: ["secrets"]
  verbs: ["get", "list", "create", "update", "delete"]
- apiGroups: [""]
  resources: ["pods"]
  verbs: ["get", "list"]
- apiGroups: [""]
  resources: ["events"]
  verbs: ["list"]
{{- end }}
{{- end -}}
