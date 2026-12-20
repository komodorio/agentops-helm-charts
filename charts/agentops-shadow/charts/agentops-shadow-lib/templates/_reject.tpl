{{- define "agentops-shadow.rejectValue" -}}
{{- if not (regexMatch "^[0-9a-fA-F:.]+(/[0-9]+)?$" (toString .)) }}{{ fail (printf "shadow.reject: %q is not an address or CIDR" (toString .)) }}{{ end -}}
{{ . }}
{{- end }}

{{- /* The pod's own rules cannot name pods, so in-cluster peers (the proxy, DNS, LiteLLM, the kube API Service address)
   are allowed by port inside the private ranges; kube API and extraEgress by CIDR. That is wider than the NetworkPolicy,
   never narrower, so the policy still drops what the rules let through. */}}
{{- define "agentops-shadow.rejectFamily" -}}
{{- $ctx := .ctx }}
{{- $v6 := eq .tool "ip6tables" }}
{{- $s := $ctx.Values.shadow }}
{{- $ranges := list }}
{{- range $s.reject.clusterCidrs }}{{ if eq (contains ":" .) $v6 }}{{ $ranges = append $ranges . }}{{ end }}{{ end }}
{{- $tcp := list (include "agentops-shadow.proxyContainerPort" $ctx | int) ($s.proxy.service.port | int) 53 }}
{{- if $s.network.litellm.enabled }}{{ $tcp = append $tcp ($s.network.litellm.port | int) }}{{ end }}
{{- range $s.network.kubeApi.ports }}{{ $tcp = append $tcp (. | int) }}{{ end }}
{{- $tool := .tool }}
{{- range $r := $ranges }}
{{- $r = include "agentops-shadow.rejectValue" $r }}
{{- range $p := $tcp | uniq }}
{{ $tool }} -A OUTPUT -d {{ $r }} -p tcp --dport {{ $p }} -j ACCEPT
{{- end }}
{{ $tool }} -A OUTPUT -d {{ $r }} -p udp --dport 53 -j ACCEPT
{{- end }}
{{- range $c := $s.network.kubeApi.cidrs }}
{{- if eq (contains ":" $c) $v6 }}
{{- $c = include "agentops-shadow.rejectValue" $c }}
{{- range $p := $s.network.kubeApi.ports }}
{{ $tool }} -A OUTPUT -d {{ $c }} -p tcp --dport {{ $p | int }} -j ACCEPT
{{- end }}
{{- end }}
{{- end }}
{{- range $e := $s.network.extraEgress }}
{{- if eq (contains ":" $e.cidr) $v6 }}
{{- $cidr := include "agentops-shadow.rejectValue" $e.cidr }}
{{- range $p := $e.ports }}
{{ $tool }} -A OUTPUT -d {{ $cidr }} -p tcp --dport {{ $p | int }} -j ACCEPT
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{- define "agentops-shadow.rejectScript" -}}
set -eu
has_v6() {
  [ -r /proc/net/if_inet6 ] && grep -qv ' lo$' /proc/net/if_inet6
}
want_v6() {
  ip6tables -S OUTPUT >/dev/null 2>&1 || has_v6
}
rules() {
  tool=$1
  "$tool" -F OUTPUT
  "$tool" -A OUTPUT -o lo -j ACCEPT
  "$tool" -A OUTPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
}
rules iptables
if want_v6; then rules ip6tables; fi
{{- include "agentops-shadow.rejectFamily" (dict "ctx" . "tool" "iptables") }}
if want_v6; then
  :
  {{- include "agentops-shadow.rejectFamily" (dict "ctx" . "tool" "ip6tables") | replace "\n" "\n  " }}
fi
if [ -n "${KUBERNETES_SERVICE_HOST:-}" ]; then
  case "$KUBERNETES_SERVICE_HOST" in
    *:*) kube_tool=ip6tables ;;
    *) kube_tool=iptables ;;
  esac
  "$kube_tool" -A OUTPUT -d "$KUBERNETES_SERVICE_HOST" -p tcp --dport "${KUBERNETES_SERVICE_PORT:-443}" -j ACCEPT
fi
iptables -A OUTPUT -j REJECT --reject-with icmp-host-unreachable
if want_v6; then ip6tables -A OUTPUT -j REJECT --reject-with icmp6-addr-unreachable; fi
{{ end }}
