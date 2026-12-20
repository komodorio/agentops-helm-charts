{{- /* The shadow worker's egress goes to the shadow egress proxy; the NetworkPolicy blocks every other path. */}}
{{- define "agent-base.shadow.proxyEnv" -}}
{{- $p := .Values.shadow.proxy }}
{{- $reserved := list "HTTP_PROXY" "HTTPS_PROXY" "http_proxy" "https_proxy" "NO_PROXY" "no_proxy" "NODE_USE_ENV_PROXY" "NODE_OPTIONS" "SSL_CERT_FILE" "REQUESTS_CA_BUNDLE" "CURL_CA_BUNDLE" "NODE_EXTRA_CA_CERTS" "AWS_CA_BUNDLE" "GIT_SSL_CAINFO" }}
{{- range .Values.env }}
{{- if has .name $reserved }}{{ fail (printf "env %s cannot be set on a shadow pod: the shadow proxy owns it" .name) }}{{ end }}
{{- end }}
{{- $cpHost := (urlParse (.Values.controlplane.url | default "")).hostname }}
{{- range $p.noProxy }}
{{- if and $cpHost (include "agent-base.shadow.patternCovers" (list . $cpHost)) }}{{ fail (printf "shadow.proxy.noProxy entry %q sends the worker straight to the control plane (%s), around the shadow proxy's checks" . $cpHost) }}{{ end }}
{{- end }}
{{- $noProxy := join "," $p.noProxy }}
{{- range list "HTTP_PROXY" "HTTPS_PROXY" "http_proxy" "https_proxy" }}
- name: {{ . }}
  value: {{ $p.url | quote }}
{{- end }}
- name: NO_PROXY
  value: {{ $noProxy | quote }}
- name: no_proxy
  value: {{ $noProxy | quote }}
- name: NODE_USE_ENV_PROXY
  value: "1"
{{- range list "SSL_CERT_FILE" "REQUESTS_CA_BUNDLE" "CURL_CA_BUNDLE" "NODE_EXTRA_CA_CERTS" "AWS_CA_BUNDLE" "GIT_SSL_CAINFO" }}
- name: {{ . }}
  value: /etc/shadow-ca/ca.crt
{{- end }}
{{- if $p.image }}
- name: NODE_OPTIONS
  value: "--require /node-preload/preload.js"
{{- end }}
{{- end }}

{{- define "agent-base.shadow.preloadInit" -}}
{{- if .Values.shadow.proxy.image }}
- name: shadow-node-preload
  image: {{ .Values.shadow.proxy.image | quote }}
  command: [cp, -R, /node-preload/., /preload/]
  resources:
    requests: {cpu: 10m, memory: 16Mi}
    limits: {cpu: 100m, memory: 64Mi}
  securityContext:
    {{- include "agent-base.shadow.securityContext" . | nindent 4 }}
  volumeMounts:
    - {name: node-preload, mountPath: /preload}
{{- end }}
{{- end }}

{{- define "agent-base.shadow.proxyMounts" -}}
- {name: shadow-ca, mountPath: /etc/shadow-ca, readOnly: true}
{{- if .Values.shadow.proxy.image }}
- {name: node-preload, mountPath: /node-preload, readOnly: true}
{{- end }}
{{- end }}

{{- define "agent-base.shadow.proxyVolumes" -}}
{{- if .Values.shadow.proxy.image }}
- name: node-preload
  emptyDir: {sizeLimit: 32Mi}
{{- end }}
{{- end }}

{{- /* "true" when a NO_PROXY-style pattern covers a host, as curl, Go, requests and httpx match it: "*", the host
   itself, or a domain of it, whether written "x", ".x" or "*.x". */}}
{{- define "agent-base.shadow.patternCovers" -}}
{{- $pattern := index . 0 | toString | lower | trimPrefix "*" | trimPrefix "." }}
{{- $host := index . 1 | toString | lower }}
{{- if or (eq $pattern "") (eq $pattern $host) (hasSuffix (printf ".%s" $pattern) $host) }}true{{ end }}
{{- end }}
