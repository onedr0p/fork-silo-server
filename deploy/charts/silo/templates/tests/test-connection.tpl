apiVersion: v1
kind: Pod
metadata:
  name: {{ include "silo.componentName" (dict "context" . "suffix" "test-connection") }}
  namespace: {{ .Release.Namespace }}
  labels:
    helm.sh/chart: {{ include "silo.chart" . }}
    app.kubernetes.io/instance: {{ .Release.Name }}
    app.kubernetes.io/component: test
    app.kubernetes.io/managed-by: {{ .Release.Service }}
  annotations:
    helm.sh/hook: test
    helm.sh/hook-delete-policy: before-hook-creation
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  {{- with .Values.imagePullSecrets }}
  imagePullSecrets:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  securityContext:
    runAsNonRoot: true
    runAsUser: 65532
    runAsGroup: 65532
    seccompProfile:
      type: RuntimeDefault
  containers:
    - name: server
      # Silo's own image has curl, so the test pulls nothing else.
      image: {{ include "silo.image" . | quote }}
      imagePullPolicy: {{ .Values.image.pullPolicy }}
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities:
          drop:
            - ALL
      command:
        - curl
      args:
        - -fsS
        - --retry
        - "5"
        - --retry-connrefused
        - --retry-delay
        - "2"
        - {{ include "silo.serverUrl" . }}/api/v1/ready
