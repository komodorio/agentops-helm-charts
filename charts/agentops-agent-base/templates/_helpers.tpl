{{- define "agent-base.instructionsFilename" -}}
{{- if .Values.agent.instructionsFilename -}}
{{- .Values.agent.instructionsFilename -}}
{{- else if and .Values.agent.instructions (eq (base .Values.image.repository) "agentops-adk-base") -}}
instructions
{{- end -}}
{{- end -}}

{{- define "agent-base.fullname" -}}
{{- $name := default .Chart.Name .Values.fullnameOverride -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "agent-base.commonLabels" -}}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version | replace "+" "_" }}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/component: worker
kaop.komodor.com/agent-id: {{ .Values.agent.agentId | quote }}
agentops.komodor.io/agent-id: {{ .Values.agent.agentId | quote }}
{{- end -}}

{{- define "agent-base.selectorLabels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "agent-base.serviceAccountName" -}}
{{- if (include "agent-base.shadow.enforced" .) -}}
{{- .Values.shadow.serviceAccountName -}}
{{- else if .Values.serviceAccount.name -}}
{{- .Values.serviceAccount.name -}}
{{- else -}}
{{- include "agent-base.fullname" . -}}
{{- end -}}
{{- end -}}

{{- define "agent-base.image" -}}
{{- $tag := .Values.image.tag | default .Chart.AppVersion -}}
{{- if .Values.image.registry -}}
{{- printf "%s/%s:%s" .Values.image.registry .Values.image.repository $tag -}}
{{- else -}}
{{- printf "%s:%s" .Values.image.repository $tag -}}
{{- end -}}
{{- end -}}

{{- /* The shutdown budget's three values, nil-safe. `helm upgrade --reuse-values` pins the
       INSTALLED release's defaults, so a key added later is absent at render time — nil here gave
       an empty drain env and a grace period of 0. `default` cannot be used: it would read a
       deliberate 0 as absent too. Fallbacks mirror values.yaml. */ -}}
{{- define "agent-base.preStopDrainSeconds" -}}
{{- if kindIs "invalid" .Values.preStopDrainSeconds }}5{{ else }}{{ int .Values.preStopDrainSeconds }}{{ end -}}
{{- end -}}

{{- define "agent-base.runDrainSeconds" -}}
{{- if kindIs "invalid" .Values.runDrainSeconds }}900{{ else }}{{ int .Values.runDrainSeconds }}{{ end -}}
{{- end -}}

{{- define "agent-base.shutdownExitMarginSeconds" -}}
{{- if kindIs "invalid" .Values.shutdownExitMarginSeconds }}90{{ else }}{{ int .Values.shutdownExitMarginSeconds }}{{ end -}}
{{- end -}}

{{- /* Pod shutdown budget: preStop + run drain + exit margin. What the grace period must be. */ -}}
{{- define "agent-base.shutdownBudget" -}}
{{- add (include "agent-base.preStopDrainSeconds" . | int) (include "agent-base.runDrainSeconds" . | int) (include "agent-base.shutdownExitMarginSeconds" . | int) -}}
{{- end -}}

{{- /* Name of the Secret holding the worker token (and optional LLM key). */ -}}
{{- define "agent-base.workerTokenSecretName" -}}
{{- if .Values.controlplane.workerToken.existingSecret -}}
{{- .Values.controlplane.workerToken.existingSecret -}}
{{- else -}}
{{- printf "%s-worker-token" (include "agent-base.fullname" .) -}}
{{- end -}}
{{- end -}}

{{- define "agent-base.llmSecretName" -}}
{{- if .Values.llm.anthropicApiKey.existingSecret -}}
{{- .Values.llm.anthropicApiKey.existingSecret -}}
{{- else -}}
{{- printf "%s-llm" (include "agent-base.fullname" .) -}}
{{- end -}}
{{- end -}}

{{- /*
The authoritative LLM mode: "byo" or "cloud". When llm.mode is set it wins outright, so every
template reads only that mode's fields and a stale key from the other mode (left behind by a
`helm upgrade` value-merge) is ignored rather than fatal. When llm.mode is blank we infer it from
whichever field is present — safe because validateLlm has already refused "both" in that case.
*/ -}}
{{- define "agent-base.llmMode" -}}
{{- if .Values.llm.mode -}}
{{- .Values.llm.mode -}}
{{- else if .Values.llm.credentialRef -}}
cloud
{{- else -}}
byo
{{- end -}}
{{- end -}}

{{- /* Fail fast on misconfiguration. With llm.mode set, only that mode's key is required (the other is
ignored); with it blank, keep the legacy "exactly one, never both" rule. */ -}}
{{- define "agent-base.validateLlm" -}}
{{- if not .Values.llm.disabled -}}
{{- $byo := or .Values.llm.anthropicApiKey.value .Values.llm.anthropicApiKey.existingSecret -}}
{{- $cp := .Values.llm.credentialRef -}}
{{- $mode := .Values.llm.mode -}}
{{- if eq $mode "cloud" -}}
{{- if not $cp -}}{{- fail "llm.mode=cloud requires llm.credentialRef" -}}{{- end -}}
{{- else if eq $mode "byo" -}}
{{- if not $byo -}}{{- fail "llm.mode=byo requires llm.anthropicApiKey.value or llm.anthropicApiKey.existingSecret" -}}{{- end -}}
{{- else if $mode -}}
{{- fail (printf "llm.mode must be \"byo\", \"cloud\" or empty, got %q" $mode) -}}
{{- else -}}
{{- if and $byo $cp -}}
{{- fail "llm: provide EXACTLY ONE of llm.anthropicApiKey (BYO) or llm.credentialRef (CP-managed), not both — or set llm.mode to pick one" -}}
{{- end -}}
{{- if and (not $byo) (not $cp) -}}
{{- fail "llm: provide an LLM key via llm.anthropicApiKey.value/existingSecret (BYO) OR set llm.credentialRef (CP-managed)" -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /* Koperator and KEDA cannot both scale the Deployment: koperator reports scaler_conflict and scales nothing. */ -}}
{{- define "agent-base.nativeScaled" -}}
{{- $nativeScaled := (.Values.autoscaling.native).enabled -}}
{{- if and $nativeScaled .Values.autoscaling.keda.enabled -}}
{{- fail "autoscaling.native.enabled and autoscaling.keda.enabled cannot both be true: koperator does not scale a Deployment that a KEDA ScaledObject targets. Turn one off." -}}
{{- end -}}
{{- if $nativeScaled }}true{{ end -}}
{{- end -}}
