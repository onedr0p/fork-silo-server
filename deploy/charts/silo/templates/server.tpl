{{- $server := .Values.server -}}
{{- if not .Values.database.existingSecret -}}
{{- fail "database.existingSecret is required: the Secret holding the PostgreSQL connection URL" -}}
{{- end -}}
{{- if not .Values.secretKey.existingSecret -}}
{{- fail "secretKey.existingSecret is required: the Secret holding SECRET_KEY. Create it once and back it up: Silo cannot start on its database without the same key" -}}
{{- end -}}
{{- if not $server.persistence.data.existingClaim -}}
{{- fail "server.persistence.data.existingClaim is required: the PersistentVolumeClaim mounted at /var/lib/silo" -}}
{{- end -}}
{{- if and .Values.redis.url .Values.redis.existingSecret -}}
{{- fail "redis.url and redis.existingSecret are mutually exclusive" -}}
{{- end -}}
{{- if and (gt (int $server.replicas) 1) (not .Values.redis.url) (not .Values.redis.existingSecret) -}}
{{- fail "server.replicas above 1 requires Redis: set redis.url or redis.existingSecret" -}}
{{- end -}}
{{- if and (gt (int $server.replicas) 1) (not $server.persistence.downloads.existingClaim) -}}
{{- fail "server.replicas above 1 requires server.persistence.downloads.existingClaim: a server prepares a download again when it cannot find the file another server wrote" -}}
{{- end -}}
{{- if and .Values.config (or (gt (int $server.replicas) 1) (ne $server.strategy.type "Recreate")) -}}
{{- fail "config requires at most one server replica and server.strategy.type Recreate: only one server at a time can apply the deployment document" -}}
{{- end -}}
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ include "silo.serverName" . }}
  namespace: {{ .Release.Namespace }}
  labels:
    {{- include "silo.labels" . | nindent 4 }}
    app.kubernetes.io/component: server
  {{- with $server.annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  replicas: {{ $server.replicas }}
  # Longer than the startup probe allows. Kubernetes otherwise reports an upgrade
  # as failed after 10 minutes, while the server still migrates the database.
  progressDeadlineSeconds: 7800
  strategy:
    type: {{ $server.strategy.type }}
    {{- if eq $server.strategy.type "RollingUpdate" }}
    # Written out because Helm can only clear fields it set, and Kubernetes
    # refuses Recreate while the ones it filled in are still there.
    rollingUpdate:
      maxSurge: {{ dig "rollingUpdate" "maxSurge" "25%" $server.strategy }}
      maxUnavailable: {{ dig "rollingUpdate" "maxUnavailable" "25%" $server.strategy }}
    {{- end }}
  selector:
    matchLabels:
      {{- include "silo.selectorLabels" . | nindent 6 }}
      app.kubernetes.io/component: server
  template:
    metadata:
      labels:
        {{- include "silo.podLabels" (dict "context" . "component" "server" "podLabels" $server.podLabels) | nindent 8 }}
      {{- if or .Values.config .Values.transcode.enabled $server.podAnnotations }}
      annotations:
        {{- if or .Values.config .Values.transcode.enabled }}
        checksum/config: {{ include (print $.Template.BasePath "/configmap.tpl") . | sha256sum }}
        {{- end }}
        {{- with $server.podAnnotations }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
      {{- end }}
    spec:
      enableServiceLinks: false
      automountServiceAccountToken: false
      # The steps after the shutdown delay take up to about 115 seconds.
      terminationGracePeriodSeconds: {{ add (int $server.shutdownDelaySeconds) 125 }}
      {{- with .Values.imagePullSecrets }}
      imagePullSecrets:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $server.runtimeClassName }}
      runtimeClassName: {{ . | quote }}
      {{- end }}
      {{- with $server.priorityClassName }}
      priorityClassName: {{ . | quote }}
      {{- end }}
      {{- with $server.podSecurityContext }}
      securityContext:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $server.resourceClaims }}
      resourceClaims:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $server.initContainers }}
      initContainers:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      containers:
        - name: server
          image: {{ include "silo.image" . | quote }}
          imagePullPolicy: {{ .Values.image.pullPolicy }}
          command:
            - silo
          {{- with $server.securityContext }}
          securityContext:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          {{- $serverEnv := include "silo.serverEnv" . | fromYamlArray }}
          env:
            {{- if gt (int $server.replicas) 1 }}
            - name: POD_IP
              valueFrom:
                fieldRef:
                  fieldPath: status.podIP
            {{- if not (hasKey $server.env "SILO_PEER_URL") }}
            - name: SILO_PEER_URL
              value: http://$(POD_IP):8080
            {{- end }}
            {{- end }}
            {{- concat $serverEnv (include "silo.env" (dict "env" $server.env "reserved" $serverEnv "component" "server") | fromYamlArray) | toYaml | nindent 12 }}
          {{- with $server.envFrom }}
          envFrom:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          ports:
            - name: http
              containerPort: 8080
              protocol: TCP
            - name: jellyfin
              containerPort: 8096
              protocol: TCP
            - name: audiobookshelf
              containerPort: 13378
              protocol: TCP
            {{- if .Values.metrics.enabled }}
            - name: metrics
              containerPort: 9090
              protocol: TCP
            {{- end }}
          {{- with $server.livenessProbe }}
          livenessProbe:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          {{- with $server.readinessProbe }}
          readinessProbe:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          {{- with $server.startupProbe }}
          startupProbe:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          {{- with $server.resources }}
          resources:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          volumeMounts:
            - name: data
              mountPath: /var/lib/silo
            - name: scratch
              mountPath: /tmp
            {{- if $server.persistence.downloads.existingClaim }}
            - name: downloads
              mountPath: /tmp/silo-download-artifacts
            {{- end }}
            {{- if .Values.config }}
            - name: config
              mountPath: /etc/silo/config
              readOnly: true
            {{- end }}
            {{- if .Values.transcode.enabled }}
            - name: transcode-nodes
              mountPath: /etc/silo/transcode-nodes
              readOnly: true
            - name: transcode-keys
              mountPath: /etc/silo/transcode-keys
              readOnly: true
            {{- end }}
            {{- with .Values.media }}
            {{- include "silo.mediaVolumeMounts" . | trim | nindent 12 }}
            {{- end }}
            {{- with $server.volumeMounts }}
            {{- toYaml . | nindent 12 }}
            {{- end }}
      volumes:
        - name: data
          persistentVolumeClaim:
            claimName: {{ $server.persistence.data.existingClaim | quote }}
        - name: scratch
          {{- toYaml $server.scratch | nindent 10 }}
        {{- with $server.persistence.downloads.existingClaim }}
        - name: downloads
          persistentVolumeClaim:
            claimName: {{ . | quote }}
        {{- end }}
        {{- if .Values.config }}
        - name: config
          configMap:
            name: {{ include "silo.componentName" (dict "context" . "suffix" "config") }}
        {{- end }}
        {{- if .Values.transcode.enabled }}
        - name: transcode-nodes
          configMap:
            name: {{ include "silo.componentName" (dict "context" . "suffix" "transcode-nodes") }}
        - name: transcode-keys
          secret:
            secretName: {{ .Values.transcode.existingSecret | quote }}
        {{- end }}
        {{- with .Values.media }}
        {{- include "silo.mediaVolumes" . | trim | nindent 8 }}
        {{- end }}
        {{- with $server.volumes }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
      {{- with $server.nodeSelector }}
      nodeSelector:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $server.affinity }}
      affinity:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $server.tolerations }}
      tolerations:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $server.topologySpreadConstraints }}
      topologySpreadConstraints:
        {{- toYaml . | nindent 8 }}
      {{- end }}
