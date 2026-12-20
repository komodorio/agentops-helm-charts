{{- /* A published chart pins the proxy by digest in preloadImage. Without it the tag is `signed`, the tag shadow-proxy-image.yml publishes: the proxy has its own tags, never koperator's image.tag or appVersion. */}}
{{- define "agentops-shadow.proxyImage" -}}
{{- if .Values.shadow.proxy.preloadImage -}}
{{- .Values.shadow.proxy.preloadImage -}}
{{- else -}}
{{- $p := .Values.shadow.proxy.image -}}
{{- $tag := $p.tag | default "signed" -}}
{{- $registry := $p.registry | default .Values.image.registry -}}
{{- if $registry }}{{ printf "%s/%s:%s" $registry $p.repository $tag }}{{ else }}{{ printf "%s:%s" $p.repository $tag }}{{ end -}}
{{- end -}}
{{- end }}

{{- define "agentops-shadow.proxyLabels" -}}
{{ include "agentops-shadow.labels" . }}
app.kubernetes.io/component: shadow-egress-proxy
kaop.komodor.com/shadow-infra: "true"
agentops.komodor.io/shadow-infra: "true"
{{ toYaml .Values.shadow.proxy.podLabels }}
{{- end }}

{{- /* The image listens here; network policies match the pod port, never the Service port. */}}
{{- define "agentops-shadow.proxyContainerPort" -}}8080{{- end }}

{{- define "agentops-shadow.protocolHosts" -}}
{{- $entries := list -}}
{{- range $host, $protocol := . -}}
{{- $entries = append $entries (printf "%s=%s" $host $protocol) -}}
{{- end -}}
{{- join "," $entries -}}
{{- end }}

{{- /* "true" when a NO_PROXY-style pattern covers a host, as curl, Go, requests and httpx match it: "*", the host
   itself, or a domain of it, whether written "x", ".x" or "*.x". */}}
{{- define "agentops-shadow.patternCovers" -}}
{{- $pattern := index . 0 | toString | lower | trimPrefix "*" | trimPrefix "." }}
{{- $host := index . 1 | toString | lower }}
{{- if or (eq $pattern "") (eq $pattern $host) (hasSuffix (printf ".%s" $pattern) $host) }}true{{ end }}
{{- end }}

{{- /* A route around the proxy to the control plane skips its frame sniffing, credential check and hold: fail the render. */}}
{{- define "agentops-shadow.controlPlaneBypass" -}}
{{- $p := .Values.shadow.proxy }}
{{- $cpHost := (urlParse (include "agentops-shadow.controlPlaneUrl" .)).hostname }}
{{- $names := prepend ($p.hosts.controlPlaneAliases | default list) $cpHost }}
{{- range $p.kubeEndpoints }}
{{- $host := regexReplaceAll ":[0-9]+$" (toString .) "" | trimAll "[]" }}
{{- $endpoint := . }}
{{- range $names }}
{{- if or (eq (lower $host) (lower .)) (and (regexMatch "^[*.]" .) (include "agentops-shadow.patternCovers" (list . $host))) }}{{ fail (printf "shadow.proxy.kubeEndpoints entry %q reaches the control plane (%s) around the proxy's checks" $endpoint .) }}{{ end }}
{{- end }}
{{- end }}
{{- $cpCidrs := list (printf "%s/32" $cpHost) (printf "%s/128" $cpHost) }}
{{- range $p.network.controlPlane }}
{{- with .ipBlock }}{{ $cpCidrs = append $cpCidrs .cidr }}{{ end }}
{{- end }}
{{- range .Values.shadow.network.extraEgress }}
{{- if has .cidr $cpCidrs }}{{ fail (printf "shadow.network.extraEgress cidr %q lets a shadow pod reach the control plane around the proxy" .cidr) }}{{ end }}
{{- end }}
{{- end }}

{{- /* A shadow egress CIDR wider than /16 (IPv4) or /48 (IPv6) is refused unless shadow.network.allowWideCidrs is set. */}}
{{- define "agentops-shadow.narrowCidr" -}}
{{- $cidr := index . 0 | toString }}
{{- $key := index . 1 }}
{{- $root := index . 2 }}
{{- if not (regexMatch "^[0-9A-Fa-f:.]+/[0-9]+$" $cidr) }}{{ fail (printf "%s entry %q is not a CIDR" $key $cidr) }}{{ end }}
{{- $bits := regexReplaceAll "^.*/" $cidr "" | atoi }}
{{- $floor := ternary 48 16 (contains ":" $cidr) }}
{{- if and (lt $bits $floor) (not $root.Values.shadow.network.allowWideCidrs) }}
{{- fail (printf "%s entry %q is wider than /%d: set shadow.network.allowWideCidrs=true if the range is intended" $key $cidr $floor) }}
{{- end }}
{{- end }}
