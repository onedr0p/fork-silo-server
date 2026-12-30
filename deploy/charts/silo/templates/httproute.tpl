{{- if .Values.httpRoute.enabled -}}
{{- if not .Values.httpRoute.parentRefs -}}
{{- fail "httpRoute.parentRefs is required: the Gateway the route attaches to" -}}
{{- end -}}
{{- $routes := list (dict "suffix" "server" "hostnames" .Values.httpRoute.hostnames "port" .Values.server.service.port) -}}
{{- with .Values.httpRoute.jellyfin.hostnames -}}
{{- $routes = append $routes (dict "suffix" "jellyfin" "hostnames" . "port" 8096) -}}
{{- end -}}
{{- with .Values.httpRoute.audiobookshelf.hostnames -}}
{{- $routes = append $routes (dict "suffix" "audiobookshelf" "hostnames" . "port" 13378) -}}
{{- end -}}
{{- range $routes }}
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: {{ include "silo.componentName" (dict "context" $ "suffix" .suffix) }}
  namespace: {{ $.Release.Namespace }}
  labels:
    {{- include "silo.labels" $ | nindent 4 }}
    app.kubernetes.io/component: server
    {{- with $.Values.httpRoute.labels }}
    {{- toYaml . | nindent 4 }}
    {{- end }}
  {{- with $.Values.httpRoute.annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  parentRefs:
    {{- toYaml $.Values.httpRoute.parentRefs | nindent 4 }}
  {{- with .hostnames }}
  hostnames:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  rules:
    - backendRefs:
        - name: {{ include "silo.serverName" $ }}
          port: {{ .port }}
      {{- with $.Values.httpRoute.timeouts }}
      timeouts:
        {{- toYaml . | nindent 8 }}
      {{- end }}
{{- end }}
{{- end }}
