{{- define "llm.labels" -}}
app.kubernetes.io/part-of: llm-stack
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
{{- end -}}

{{- define "llm.modelUri" -}}
gs://{{ required "model.bucket is required" .Values.model.bucket }}/{{ trimSuffix "/" .Values.model.prefix }}
{{- end -}}

{{- define "llm.vllmNamespaceSelector" -}}
namespace="{{ .Release.Namespace }}"
{{- end -}}
