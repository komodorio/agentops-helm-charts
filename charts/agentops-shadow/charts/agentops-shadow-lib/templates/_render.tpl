{{- define "agentops-shadow.render" -}}
---
{{ include "agentops-shadow.obj.admission" . }}
---
{{ include "agentops-shadow.obj.configmaps" . }}
---
{{ include "agentops-shadow.obj.control-deployment" . }}
---
{{ include "agentops-shadow.obj.networkpolicy" . }}
---
{{ include "agentops-shadow.obj.proxy-deployment" . }}
---
{{ include "agentops-shadow.obj.proxy-networkpolicy" . }}
---
{{ include "agentops-shadow.obj.proxy-rbac" . }}
---
{{ include "agentops-shadow.obj.rbac" . }}
---
{{ include "agentops-shadow.obj.vpc-cni-check" . }}
{{- include "agentops-shadow.requireSafeControlPlaneUrl" . -}}
{{- end }}
