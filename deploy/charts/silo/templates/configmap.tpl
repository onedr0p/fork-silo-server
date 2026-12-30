{{- if .Values.config }}
apiVersion: v1
kind: ConfigMap
metadata:
  name: {{ include "silo.componentName" (dict "context" . "suffix" "config") }}
  namespace: {{ .Release.Namespace }}
  labels:
    {{- include "silo.labels" . | nindent 4 }}
data:
  config.yaml: |
    {{- toYaml .Values.config | nindent 4 }}
{{- end }}
{{- if .Values.transcode.enabled }}
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: {{ include "silo.componentName" (dict "context" . "suffix" "transcode-nodes") }}
  namespace: {{ .Release.Namespace }}
  labels:
    {{- include "silo.labels" . | nindent 4 }}
data:
  nodes.yaml: |
    apiVersion: 1
    nodes:
      {{- if not (int .Values.transcode.replicas) }} {}{{ end }}
      {{- range $ordinal := until (int .Values.transcode.replicas) }}
      {{- $pod := printf "%s-%d" (include "silo.transcodeName" $) $ordinal }}
      {{ $pod }}:
        url: {{ include "silo.transcodeUrl" (dict "context" $ "pod" $pod) }}
        key:
          fromFile: /etc/silo/transcode-keys/{{ $pod }}
      {{- end }}
{{- end }}
