{{- $transcode := .Values.transcode -}}
{{- if $transcode.enabled -}}
{{- if not $transcode.existingSecret -}}
{{- fail "transcode.existingSecret is required: the Secret holding one node key per transcode pod, under the pod's name" -}}
{{- end -}}
apiVersion: apps/v1
kind: StatefulSet
metadata:
  name: {{ include "silo.transcodeName" . }}
  namespace: {{ .Release.Namespace }}
  labels:
    {{- include "silo.labels" . | nindent 4 }}
    app.kubernetes.io/component: transcode
  {{- with $transcode.annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  replicas: {{ $transcode.replicas }}
  serviceName: {{ include "silo.transcodeName" . }}
  podManagementPolicy: Parallel
  selector:
    matchLabels:
      {{- include "silo.selectorLabels" . | nindent 6 }}
      app.kubernetes.io/component: transcode
  template:
    metadata:
      labels:
        {{- include "silo.podLabels" (dict "context" . "component" "transcode" "podLabels" $transcode.podLabels) | nindent 8 }}
      {{- with $transcode.podAnnotations }}
      annotations:
        {{- toYaml . | nindent 8 }}
      {{- end }}
    spec:
      enableServiceLinks: false
      automountServiceAccountToken: false
      terminationGracePeriodSeconds: {{ add (int $transcode.drainTimeoutSeconds) 60 }}
      {{- with .Values.imagePullSecrets }}
      imagePullSecrets:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $transcode.runtimeClassName }}
      runtimeClassName: {{ . | quote }}
      {{- end }}
      {{- with $transcode.priorityClassName }}
      priorityClassName: {{ . | quote }}
      {{- end }}
      {{- with $transcode.podSecurityContext }}
      securityContext:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $transcode.resourceClaims }}
      resourceClaims:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $transcode.initContainers }}
      initContainers:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      containers:
        - name: transcode
          image: {{ include "silo.image" . | quote }}
          imagePullPolicy: {{ .Values.image.pullPolicy }}
          command:
            - silo
          {{- with $transcode.securityContext }}
          securityContext:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          {{- $transcodeEnv := include "silo.transcodeEnv" . | fromYamlArray }}
          env:
            {{- concat $transcodeEnv (include "silo.env" (dict "env" $transcode.env "reserved" $transcodeEnv "component" "transcode") | fromYamlArray) | toYaml | nindent 12 }}
          {{- with $transcode.envFrom }}
          envFrom:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          ports:
            - name: http
              containerPort: 8080
              protocol: TCP
          {{- with $transcode.livenessProbe }}
          livenessProbe:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          {{- with $transcode.readinessProbe }}
          readinessProbe:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          {{- with $transcode.startupProbe }}
          startupProbe:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          {{- with $transcode.resources }}
          resources:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          volumeMounts:
            - name: scratch
              mountPath: /tmp
            # Only this pod's key: a node must not hold another node's.
            - name: node-key
              mountPath: /etc/silo/node-key
              subPathExpr: $(POD_NAME)
              readOnly: true
            {{- if eq $transcode.sourceAccess "local" }}
            {{- with .Values.media }}
            {{- include "silo.mediaVolumeMounts" . | trim | nindent 12 }}
            {{- end }}
            {{- end }}
            {{- with $transcode.volumeMounts }}
            {{- toYaml . | nindent 12 }}
            {{- end }}
      volumes:
        - name: scratch
          {{- toYaml $transcode.scratch | nindent 10 }}
        - name: node-key
          secret:
            secretName: {{ $transcode.existingSecret | quote }}
        {{- if eq $transcode.sourceAccess "local" }}
        {{- with .Values.media }}
        {{- include "silo.mediaVolumes" . | trim | nindent 8 }}
        {{- end }}
        {{- end }}
        {{- with $transcode.volumes }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
      {{- with $transcode.nodeSelector }}
      nodeSelector:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $transcode.affinity }}
      affinity:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $transcode.tolerations }}
      tolerations:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $transcode.topologySpreadConstraints }}
      topologySpreadConstraints:
        {{- toYaml . | nindent 8 }}
      {{- end }}
{{- end }}
