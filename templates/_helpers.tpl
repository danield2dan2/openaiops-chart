{{- define "openaiops.name" -}}{{ .Chart.Name }}{{- end -}}
{{- define "openaiops.fullname" -}}{{ printf "%s-%s" .Release.Name .Chart.Name | trunc 50 | trimSuffix "-" }}{{- end -}}
{{- define "openaiops.labels" -}}
app.kubernetes.io/name: {{ include "openaiops.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end -}}
{{- define "openaiops.selector" -}}
app.kubernetes.io/name: {{ include "openaiops.name" .ctx }}
app.kubernetes.io/instance: {{ .ctx.Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}
{{- define "openaiops.image" -}}
{{- if not .img.repository -}}{{- fail "defina image.backend.repository e image.frontend.repository (imagens no seu registry)" -}}{{- end -}}
{{- if .img.digest -}}{{ .img.repository }}@{{ .img.digest }}{{- else -}}{{ .img.repository }}:{{ default .appVersion .img.tag }}{{- end -}}
{{- end -}}
{{- define "openaiops.secretName" -}}{{ default (printf "%s-secrets" (include "openaiops.fullname" .)) .Values.secrets.existingSecret }}{{- end -}}
{{- define "openaiops.dbSecretName" -}}
{{- if .Values.postgres.enabled -}}{{ include "openaiops.secretName" . }}
{{- else if .Values.externalDatabase.existingSecret -}}{{ .Values.externalDatabase.existingSecret }}
{{- else -}}{{ printf "%s-db" (include "openaiops.fullname" .) }}{{- end -}}
{{- end -}}
{{- define "openaiops.scheme" -}}{{ if .Values.ingress.tls.enabled }}https{{ else }}http{{ end }}{{- end -}}
{{- define "openaiops.pgImage" -}}
{{ include "openaiops.image" (dict "img" .Values.postgres.image "appVersion" .Values.postgres.image.tag) }}
{{- end -}}
