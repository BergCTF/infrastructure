{{- define "cluster-template.infraPath" -}}
{{- $root := trimAll "/" (.root | default "") -}}
{{- printf "%s/%s" $root .path | trimPrefix "/" -}}
{{- end -}}
