{{- define "silo.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "silo.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{- /* 52 characters: a StatefulSet's name and an 11-character revision hash share one 63-character label. */ -}}
{{- define "silo.componentName" -}}
{{- printf "%s-%s" (include "silo.fullname" .context | trunc (int (sub 51 (len .suffix))) | trimSuffix "-") .suffix }}
{{- end }}

{{- define "silo.serverName" -}}
{{- include "silo.componentName" (dict "context" . "suffix" "server") }}
{{- end }}

{{- define "silo.transcodeName" -}}
{{- include "silo.componentName" (dict "context" . "suffix" "transcode") }}
{{- end }}

{{- define "silo.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "silo.labels" -}}
helm.sh/chart: {{ include "silo.chart" . }}
{{ include "silo.selectorLabels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "silo.selectorLabels" -}}
app.kubernetes.io/name: {{ include "silo.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "silo.podLabels" -}}
{{- $labels := merge (dict "app.kubernetes.io/component" .component) (include "silo.selectorLabels" .context | fromYaml) -}}
{{- range $key, $_ := .podLabels }}
{{- if hasKey $labels $key }}
{{- fail (printf "%s.podLabels.%s is set by the chart" $.component $key) }}
{{- end }}
{{- end }}
{{- toYaml (merge $labels (.podLabels | default dict)) }}
{{- end }}

{{- define "silo.image" -}}
{{- $image := .Values.image -}}
{{- if $image.tag -}}
{{- printf "%s:%s" $image.repository $image.tag -}}
{{- else -}}
{{- $ref := printf "%s:%s-runtime" $image.repository .Chart.AppVersion -}}
{{- if $image.digest -}}
{{- $ref = printf "%s@%s" $ref $image.digest -}}
{{- end -}}
{{- $ref -}}
{{- end -}}
{{- end }}

{{- define "silo.serverUrl" -}}
{{- printf "http://%s.%s.svc:%d" (include "silo.serverName" .) .Release.Namespace (int .Values.server.service.port) -}}
{{- end }}

{{- /* The address of one transcode pod. Every media request for a session must reach the pod that runs it. */ -}}
{{- define "silo.transcodeUrl" -}}
{{- printf "http://%s.%s.%s.svc:8080" .pod (include "silo.transcodeName" .context) .context.Release.Namespace -}}
{{- end }}

{{- define "silo.mediaVolumes" -}}
{{- range $index, $media := . }}
- name: media-{{ $index }}
  {{- toYaml $media.volume | nindent 2 }}
{{- end }}
{{- end }}

{{- define "silo.mediaVolumeMounts" -}}
{{- range $index, $media := . }}
- name: media-{{ $index }}
  mountPath: {{ $media.mountPath | quote }}
  {{- with $media.subPath }}
  subPath: {{ . | quote }}
  {{- end }}
  readOnly: true
{{- end }}
{{- end }}

{{- define "silo.serverEnv" -}}
- name: MODE
  value: {{ ternary "api" "integrated" (gt (int .Values.server.replicas) 1) }}
- name: PORT
  value: "8080"
- name: JF_PORT
  value: "8096"
- name: ABS_PORT
  value: "13378"
- name: DATABASE_URL
  valueFrom:
    secretKeyRef:
      name: {{ .Values.database.existingSecret | quote }}
      key: {{ .Values.database.key | quote }}
- name: SECRET_KEY
  valueFrom:
    secretKeyRef:
      name: {{ .Values.secretKey.existingSecret | quote }}
      key: {{ .Values.secretKey.key | quote }}
{{- if .Values.redis.existingSecret }}
- name: REDIS_URL
  valueFrom:
    secretKeyRef:
      name: {{ .Values.redis.existingSecret | quote }}
      key: {{ .Values.redis.key | quote }}
{{- else if .Values.redis.url }}
- name: REDIS_URL
  value: {{ .Values.redis.url | quote }}
{{- end }}
- name: SILO_PLUGIN_CACHE_DIR
  value: /var/lib/silo/plugins
- name: SILO_SHUTDOWN_DELAY
  value: {{ printf "%ds" (int .Values.server.shutdownDelaySeconds) }}
{{- if .Values.metrics.enabled }}
- name: SILO_METRICS_LISTEN
  value: ":9090"
{{- end }}
{{- if .Values.config }}
- name: SILO_CONFIG_FILE
  value: /etc/silo/config/config.yaml
{{- end }}
{{- if .Values.transcode.enabled }}
- name: SILO_TRANSCODE_NODES_FILE
  value: /etc/silo/transcode-nodes/nodes.yaml
{{- end }}
{{- end }}

{{- define "silo.transcodeEnv" -}}
- name: POD_NAME
  valueFrom:
    fieldRef:
      fieldPath: metadata.name
- name: MODE
  value: transcode
- name: PORT
  value: "8080"
- name: SILO_CORE_URL
  value: {{ include "silo.serverUrl" . }}
- name: SILO_NODE_KEY_FILE
  value: /etc/silo/node-key
- name: SILO_NODE_NAME
  value: $(POD_NAME)
- name: SILO_NODE_URL
  value: {{ include "silo.transcodeUrl" (dict "context" . "pod" "$(POD_NAME)") }}
- name: SILO_NODE_SOURCE_ACCESS
  value: {{ .Values.transcode.sourceAccess }}
- name: SILO_NODE_DRAIN_TIMEOUT
  value: {{ printf "%ds" (int .Values.transcode.drainTimeoutSeconds) }}
{{- end }}

{{- /* Silo refuses a variable set together with its _FILE variant, so both names are the chart's. */ -}}
{{- define "silo.env" -}}
{{- range $name, $value := .env }}
{{- range $.reserved }}
{{- if eq (trimSuffix "_FILE" .name) (trimSuffix "_FILE" $name) }}
{{- fail (printf "%s.env.%s is set by the chart from its other values" $.component $name) }}
{{- end }}
{{- end }}
- name: {{ $name | quote }}
  {{- if kindIs "map" $value }}
  {{- toYaml $value | nindent 2 }}
  {{- else }}
  value: {{ toString $value | quote }}
  {{- end }}
{{- end }}
{{- end }}
