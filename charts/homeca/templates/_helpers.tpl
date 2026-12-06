{{/*
Expand the name of the chart.
*/}}
{{- define "homeca.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "homeca.fullname" -}}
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

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "homeca.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "homeca.labels" -}}
helm.sh/chart: {{ include "homeca.chart" . }}
{{ include "homeca.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "homeca.selectorLabels" -}}
app.kubernetes.io/name: {{ include "homeca.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Create the name of the service account to use
*/}}
{{- define "homeca.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "homeca.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Return the PVC name to mount for the HomeCA workspace.
*/}}
{{- define "homeca.pvcName" -}}
{{- if .Values.persistence.existingClaim }}
{{- .Values.persistence.existingClaim }}
{{- else }}
{{- printf "%s-data" (include "homeca.fullname" .) | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}

{{/*
Return "true" when the chart should create a Secret for HOMECA_API_TOKEN.
*/}}
{{- define "homeca.createAuthSecret" -}}
{{- if and .Values.homeca.auth.apiToken (not .Values.homeca.auth.existingSecret) }}
{{- printf "true" }}
{{- end }}
{{- end }}

{{/*
Return the Secret name holding HOMECA_API_TOKEN, or empty if authentication is not configured.
*/}}
{{- define "homeca.authSecretName" -}}
{{- if .Values.homeca.auth.existingSecret }}
{{- .Values.homeca.auth.existingSecret }}
{{- else if .Values.homeca.auth.apiToken }}
{{- printf "%s-auth" (include "homeca.fullname" .) | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
