{{- define "frink-throttle.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "frink-throttle.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name (include "frink-throttle.name" .) | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}

{{- define "frink-throttle.selectorLabels" -}}
app.kubernetes.io/name: {{ include "frink-throttle.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "frink-throttle.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{ include "frink-throttle.selectorLabels" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/* Shared by both proxied locations: the per-client limits. */}}
{{- define "frink-throttle.limits" -}}
limit_req  zone=req_plain burst={{ .Values.limits.reqBurst }} nodelay;
limit_req  zone=req_gzip  burst={{ mul .Values.limits.reqBurst (int .Values.limits.gzipMultiplier) }} nodelay;
limit_conn conn_plain {{ .Values.limits.maxConn }};
limit_conn conn_gzip  {{ mul .Values.limits.maxConn (int .Values.limits.gzipMultiplier) }};
limit_conn pod_total  {{ .Values.limits.podMaxConn }};
set $limit_rate $rate;
{{- end }}
