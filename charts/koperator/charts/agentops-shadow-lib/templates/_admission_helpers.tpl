{{- /* CEL: the volumeMount <m> is exactly this entry of the chart's pod, as a whole. m, name, path, ro and sub are the keys. */ -}}
{{- define "agentops-shadow.mountIs" -}}
({{ .m }}.name == {{ .name | toJson }} && {{ .m }}.mountPath == {{ .path | toJson }} && {{ if .ro }}(has({{ .m }}.readOnly) && {{ .m }}.readOnly == true){{ else }}(!has({{ .m }}.readOnly) || {{ .m }}.readOnly == false){{ end }} && {{ if .sub }}(has({{ .m }}.subPath) && {{ .m }}.subPath == {{ .sub | toJson }}){{ else }}(!has({{ .m }}.subPath) || {{ .m }}.subPath == ''){{ end }} && (!has({{ .m }}.subPathExpr) || {{ .m }}.subPathExpr == '') && !has({{ .m }}.mountPropagation) && !has({{ .m }}.recursiveReadOnly))
{{- end -}}

{{- /* CEL: container <c> mounts exactly the listed entries, in order. entries is a list of dicts for mountIs. */ -}}
{{- define "agentops-shadow.mountsAre" -}}
(has({{ .c }}.volumeMounts) && size({{ .c }}.volumeMounts) == {{ len .entries }}{{ range $i, $e := .entries }} && {{ include "agentops-shadow.mountIs" (dict "m" (printf "%s.volumeMounts[%d]" $.c $i) "name" $e.name "path" $e.path "ro" $e.ro "sub" $e.sub) }}{{ end }})
{{- end -}}

{{- /* CEL: the object's labels carry the shadow pod label under its configured key or the twin of that key
       under the other prefix. Pods carry both; either one makes the pod a shadow pod. dict: obj, key, val */}}
{{- define "agentops-shadow.labelled" -}}
{{- $keys := list .key -}}
{{- range $from, $to := dict "agentops.komodor.io/" "kaop.komodor.com/" "kaop.komodor.com/" "agentops.komodor.io/" -}}
{{- if hasPrefix $from $.key }}{{ $keys = append $keys (print $to (trimPrefix $from $.key)) }}{{ end -}}
{{- end -}}
{{- $terms := list -}}
{{- range $keys -}}
{{- $terms = append $terms (printf "(%s in %s.metadata.labels && %s.metadata.labels[%s] == %s)" (toJson .) $.obj $.obj (toJson .) (toJson $.val)) -}}
{{- end -}}
(has({{ .obj }}.metadata.labels) && ({{ join " || " $terms }}))
{{- end }}
