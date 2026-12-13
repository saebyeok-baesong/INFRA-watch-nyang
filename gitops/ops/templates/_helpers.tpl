{{- define "ops.image" -}}
{{ required "gitops/apps/images.yaml 에 ops 가 없다" .Values.ops }}
{{- end }}

{{/* 네 워크로드의 Pod 가 같은 것: ops 노드, 비root. 클러스터 API 는 부르지 않는다 */}}
{{- define "ops.pod" -}}
automountServiceAccountToken: false
nodeSelector:
  role: ops
tolerations:
  - { key: role, operator: Equal, value: ops, effect: NoSchedule }
securityContext:
  runAsNonRoot: true
  # OPS Dockerfile 의 USER
  runAsUser: 10001
{{- end }}

{{- define "ops.container" -}}
allowPrivilegeEscalation: false
capabilities: { drop: [ALL] }
{{- end }}
