apiVersion: v1
kind: Service
metadata:
  name: {{ include "silo.serverName" . }}
  namespace: {{ .Release.Namespace }}
  labels:
    {{- include "silo.labels" . | nindent 4 }}
    app.kubernetes.io/component: server
  {{- with .Values.server.service.annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  type: {{ .Values.server.service.type }}
  ports:
    - name: http
      port: {{ .Values.server.service.port }}
      targetPort: http
      protocol: TCP
    - name: jellyfin
      port: 8096
      targetPort: jellyfin
      protocol: TCP
    - name: audiobookshelf
      port: 13378
      targetPort: audiobookshelf
      protocol: TCP
  selector:
    {{- include "silo.selectorLabels" . | nindent 4 }}
    app.kubernetes.io/component: server
{{- if .Values.metrics.enabled }}
---
# The metrics listener has no authentication, so it stays off the Service that
# a LoadBalancer or an Ingress can publish.
apiVersion: v1
kind: Service
metadata:
  name: {{ include "silo.componentName" (dict "context" . "suffix" "server-metrics") }}
  namespace: {{ .Release.Namespace }}
  labels:
    {{- include "silo.labels" . | nindent 4 }}
    app.kubernetes.io/component: server-metrics
spec:
  type: ClusterIP
  ports:
    - name: metrics
      port: 9090
      targetPort: metrics
      protocol: TCP
  selector:
    {{- include "silo.selectorLabels" . | nindent 4 }}
    app.kubernetes.io/component: server
{{- end }}
{{- if .Values.transcode.enabled }}
---
apiVersion: v1
kind: Service
metadata:
  name: {{ include "silo.transcodeName" . }}
  namespace: {{ .Release.Namespace }}
  labels:
    {{- include "silo.labels" . | nindent 4 }}
    app.kubernetes.io/component: transcode
spec:
  clusterIP: None
  # A draining pod is not ready, but it still serves its sessions.
  publishNotReadyAddresses: true
  ports:
    - name: http
      port: 8080
      targetPort: http
      protocol: TCP
  selector:
    {{- include "silo.selectorLabels" . | nindent 4 }}
    app.kubernetes.io/component: transcode
{{- end }}
