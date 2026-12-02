# 현재 상황 (2026-12-02 16:40 KST)

이 문서는 그 시각의 기록이다. 지금 상태는 `scripts/verify.sh doctor` 로 확인한다.

## 끝난 것

| 항목 | 상태 |
| --- | --- |
| bootstrap | 적용. state 는 S3 |
| 10-base | 적용. VPC, RDS 2대, S3, ECR, 비밀, ACM 인증서, SES 도메인 확인 |
| 20-eks, 30-platform | 적용. EKS 1.35, 노드 2대, Argo CD, ExternalDNS, External Secrets, LB Controller |
| 도메인 | `watchnyang.click`, HTTPS 동작 |
| 앱 | SERVICE `43b3911` 이미지로 migrate, api, web 동작. 관리자 로그인 성공 |

## 첫 배포에서 고친 문제

| 증상 | 원인 | 수정 |
| --- | --- | --- |
| GitHub Actions 가 AWS 역할을 못 씀 | OIDC `sub` 에 숫자 ID 가 붙는 형식 | INFRA #13 |
| migrate 실패 | DB 비밀번호의 특수문자 때문에 주소에 `%` 가 들어감 | SERVICE #15 |
| 도메인 레코드가 안 생김 | ExternalDNS 0.23 은 `external-dns.kubernetes.io/` 만 읽음 | INFRA #18 |
| 소유 TXT 가 안 생김 | 접두사가 없으면 최상위 도메인의 TXT 이름이 영역 밖 | INFRA #20 |

## 남은 것

- `watchnyang.click` 의 A, AAAA 는 #20 전에 만들어져 소유 TXT 가 없다. 한 번 지워서 ExternalDNS 가 다시 만들게 한다. 그 전에 클러스터를 내리면 레코드가 남고, 다시 올려도 새 NLB 로 바뀌지 않는다.
- 파일 업로드(S3, Pod Identity) 시험
- OpenAI 키. 없으면 AI 분석은 503
- SES SMTP 연결. 없으면 회원가입 인증 메일이 안 나간다
- 관측 스택(Prometheus, Grafana, Loki, Alertmanager)과 OPS 배포. `gitops/` 에 아직 없다
- 예산 알림 이메일 연락처 확인

## 주의

- `eks` 워크플로의 정리 스케줄을 믿지 않는다. 2026-12-02 에는 08:05 뒤로 16:40 까지 실행 기록이 없다. 쓰고 나면 `eks.sh down` 을 직접 실행한다.
- SERVICE 변경은 이슈로 요청한다.
