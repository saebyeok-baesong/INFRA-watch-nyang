{{- define "ops-web.pod" -}}
automountServiceAccountToken: false
nodeSelector:
  role: ops
tolerations:
  - { key: role, operator: Equal, value: ops, effect: NoSchedule }
{{- end }}

{{- define "ops-web.container" -}}
allowPrivilegeEscalation: false
capabilities: { drop: [ALL] }
{{- end }}

{{- define "ops-web.apiImage" -}}
{{ required "gitops/apps/images.yaml 에 ops-web-api 가 없다" (index .Values "ops-web-api") }}
{{- end }}
