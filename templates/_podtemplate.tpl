{{/*
Pod template bersama untuk Deployment (default) dan Argo Rollout (argoRollouts.blueGreenEnable).
*/}}
{{- define "universal-app.podTemplate" -}}
metadata:
  labels:
    {{- include "universal-app.selectorLabels" . | nindent 4 }}
spec:
  {{- with .Values.terminationGracePeriodSeconds }}
  terminationGracePeriodSeconds: {{ . }}
  {{- end }}
  {{- with .Values.imagePullSecrets }}
  imagePullSecrets:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  containers:
    - name: {{ .Chart.Name }}
      image: "{{ .Values.image.repository }}:{{ .Values.image.tag }}"
      imagePullPolicy: {{ .Values.image.pullPolicy }}
      ports:
        - name: http
          containerPort: {{ .Values.service.targetPort }}
      env:
      {{- range $key,$val := .Values.env }}
        - name: {{ $key }}
          value: {{ $val | quote }}
      {{- end }}
      {{- if .Values.healthcheck.enabled }}
      {{- with .Values.healthcheck.startupFailureThreshold }}
      # liveness/readiness baru jalan setelah startupProbe lolos (boot lambat tidak di-restart)
      startupProbe:
        httpGet:
          path: {{ $.Values.healthcheck.path }}
          port: {{ $.Values.service.targetPort }}
        initialDelaySeconds: {{ $.Values.healthcheck.initialDelaySeconds }}
        periodSeconds: {{ $.Values.healthcheck.periodSeconds }}
        timeoutSeconds: {{ $.Values.healthcheck.timeoutSeconds | default 1 }}
        failureThreshold: {{ . }}
      {{- end }}
      livenessProbe:
        httpGet:
          path: {{ .Values.healthcheck.path }}
          port: {{ .Values.service.targetPort }}
        initialDelaySeconds: {{ .Values.healthcheck.initialDelaySeconds }}
        periodSeconds: {{ .Values.healthcheck.periodSeconds }}
        timeoutSeconds: {{ .Values.healthcheck.timeoutSeconds | default 1 }}
      readinessProbe:
        httpGet:
          path: {{ .Values.healthcheck.readinessPath | default .Values.healthcheck.path }}
          port: {{ .Values.service.targetPort }}
        initialDelaySeconds: {{ .Values.healthcheck.initialDelaySeconds }}
        periodSeconds: {{ .Values.healthcheck.periodSeconds }}
        timeoutSeconds: {{ .Values.healthcheck.timeoutSeconds | default 1 }}
      {{- end }}
      {{- with .Values.lifecycle }}
      lifecycle:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      resources:
        {{- toYaml .Values.resources | nindent 8 }}
      {{- if .Values.storage.enabled }}
      volumeMounts:
        {{- range .Values.storage.mounts }}
        - name: {{ .name }}
          mountPath: {{ .mountPath }}
          {{- if .subPath }}
          subPath: {{ .subPath }}
          {{- end }}
          {{- if .readOnly }}
          readOnly: true
          {{- end }}
        {{- end }}
      {{- end }}
  {{- if .Values.storage.enabled }}
  volumes:
    {{- range .Values.storage.mounts }}
    - name: {{ .name }}
      {{- if eq .type "pvc" }}
      persistentVolumeClaim:
        claimName: {{ .claimName | default (printf "%s-%s" (include "universal-app.fullname" $) .name) }}
      {{- else if eq .type "nfs" }}
      nfs:
        server: {{ .server }}
        path: {{ .path }}
        {{- if .readOnly }}
        readOnly: true
        {{- end }}
      {{- else if eq .type "hostPath" }}
      hostPath:
        path: {{ .path }}
        type: {{ .hostPathType | default "DirectoryOrCreate" }}
      {{- else if eq .type "emptyDir" }}
      emptyDir: {}
      {{- else }}
      {{- fail (printf "storage.mounts[%s]: type '%s' tidak dikenal (pilih: pvc, nfs, hostPath, emptyDir)" .name .type) }}
      {{- end }}
    {{- end }}
  {{- end }}
{{- end }}
