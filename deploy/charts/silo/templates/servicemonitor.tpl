{{- if .Values.metrics.serviceMonitor.enabled -}}
{{- if not .Values.metrics.enabled -}}
{{- fail "metrics.serviceMonitor.enabled requires metrics.enabled" -}}
{{- end -}}
{{- $targets := list (dict "component" "server-metrics" "port" "metrics") -}}
{{- if .Values.transcode.enabled -}}
{{- $targets = append $targets (dict "component" "transcode" "port" "http") -}}
{{- end -}}
{{- range $targets }}
---
apiVersion: monitoring.coreos.com/v1
kind: ServiceMonitor
metadata:
  name: {{ include "silo.componentName" (dict "context" $ "suffix" .component) }}
  namespace: {{ $.Release.Namespace }}
  labels:
    {{- include "silo.labels" $ | nindent 4 }}
    app.kubernetes.io/component: {{ .component }}
    {{- with $.Values.metrics.serviceMonitor.labels }}
    {{- toYaml . | nindent 4 }}
    {{- end }}
spec:
  selector:
    matchLabels:
      {{- include "silo.selectorLabels" $ | nindent 6 }}
      app.kubernetes.io/component: {{ .component }}
  endpoints:
    - port: {{ .port }}
      path: /metrics
      interval: {{ $.Values.metrics.serviceMonitor.interval }}
      scrapeTimeout: {{ $.Values.metrics.serviceMonitor.scrapeTimeout }}
{{- end }}
{{- end }}
