{{- define "api.selector" -}}
app.kubernetes.io/name: headway-api
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}
{{- define "api.labels" -}}
{{ include "api.selector" . }}
app.kubernetes.io/part-of: headway
environment: {{ .Values.environment }}
{{- end }}
