{{/* Expand the name of the chart. */}}
{{- define "universal-app.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/* Create a default fully qualified app name. */}}
{{- define "universal-app.fullname" -}}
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

{{/* Common labels */}}
{{- define "universal-app.labels" -}}
helm.sh/chart: {{ include "universal-app.name" . }}-{{ .Chart.Version | replace "+" "_" }}
{{ include "universal-app.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/* Selector labels */}}
{{- define "universal-app.selectorLabels" -}}
app.kubernetes.io/name: {{ include "universal-app.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/* Create the name of the service account to use */}}
{{- define "universal-app.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "universal-app.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
  Anotasi Service (sticky Traefik + service.annotations), dalam bentuk YAML.
  Dipakai service.yaml dan ingressroute.yaml supaya nilai sticky satu sumber.
*/}}
{{- define "universal-app.serviceAnnotations" -}}
{{- /*
  Sticky session Traefik WAJIB ditulis di Service, bukan di Ingress: provider
  Kubernetes Ingress milik Traefik hanya membaca anotasi sticky dari Service backend.
  Nilainya diturunkan dari anotasi sticky nginx di `ingress.annotations` supaya
  cuma ada satu sumber nilai — cutover nginx -> Traefik tidak perlu menyentuh
  values tiap release, cukup flip `ingress.className`.
  Anotasi nginx dan Traefik dirender berbarengan; controller yang tidak memakainya
  mengabaikan milik tetangganya tanpa efek samping.
  Tidak ada padanan Traefik untuk `session-cookie-hash` dan `session-cookie-expires`,
  jadi keduanya tidak diterjemahkan.
*/}}
{{- $ann := .Values.ingress.annotations | default dict }}
{{- $sticky := dict }}
{{- $mode := .Values.service.sticky }}
{{- $on := false }}
{{- if kindIs "bool" $mode }}
{{- $on = $mode }}
{{- else }}
{{- $on = eq (index $ann "nginx.ingress.kubernetes.io/affinity" | default "" | toString) "cookie" }}
{{- end }}
{{- if $on }}
{{- $_ := set $sticky "traefik.ingress.kubernetes.io/service.sticky.cookie" "true" }}
{{- range $nginxKey, $traefikKey := dict "session-cookie-name" "name" "session-cookie-path" "path" "session-cookie-max-age" "maxage" }}
{{- with index $ann (printf "nginx.ingress.kubernetes.io/%s" $nginxKey) }}
{{- $_ := set $sticky (printf "traefik.ingress.kubernetes.io/service.sticky.cookie.%s" $traefikKey) (toString .) }}
{{- end }}
{{- end }}
{{- end }}
{{- $merged := merge (deepCopy (.Values.service.annotations | default dict)) $sticky }}
{{- with $merged }}{{ toYaml . }}{{ end }}
{{- end }}
