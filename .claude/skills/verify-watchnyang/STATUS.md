# 현재 상황 (2026-12-03 14:20 KST)

이 문서는 그 시각의 기록이다. 지금 상태는 `scripts/verify.sh doctor` 로 확인한다.

## 끝난 것

| 항목 | 상태 |
| --- | --- |
| bootstrap | 적용. state 는 S3 |
| 10-base | 적용. VPC, RDS 2대, S3, ECR, 비밀, ACM 인증서, SES 도메인 확인, 월 예산 경보 275 USD |
| 20-eks, 30-platform | 2026-12-02 에 내리고 12-03 에 다시 올림. EKS 1.35, 노드 2대 |
| 도메인 | 매무새 `maemusae.watchnyang.click`. `watchnyang.click` 은 와치냥 Web 이 나올 때까지 매무새로 임시 이동한다. 다시 올린 뒤 새 NLB 로 자동 연결되고 소유 TXT 도 생김 |
| 앱 | SERVICE `43b3911` 이미지로 migrate, api, web 동작. 관리자 로그인 성공(12-02) |
| 검사 | `verify.sh evidence` 의 14개 항목이 모두 `ok` |

## 고친 문제

| 증상 | 원인 | 수정 |
| --- | --- | --- |
| GitHub Actions 가 AWS 역할을 못 씀 | OIDC `sub` 에 숫자 ID 가 붙는 형식 | INFRA #13 |
| migrate 실패 | DB 비밀번호의 특수문자 때문에 주소에 `%` 가 들어감 | SERVICE #15 |
| 도메인 레코드가 안 생김 | ExternalDNS 0.23 은 `external-dns.kubernetes.io/` 만 읽음 | INFRA #18 |
| 소유 TXT 가 안 생김 | 접두사가 없으면 최상위 도메인의 TXT 이름이 영역 밖 | INFRA #20. 소유 표시 없던 옛 A, AAAA 는 12-02 에 지움 |
| `eks.sh down` 이 멈춤 | External Secrets 컨트롤러가 먼저 지워져 ExternalSecret finalizer 가 안 풀림 | INFRA #26 (병합 전). 실제 down 으로는 아직 확인하지 않음 |
| `leftovers` 가 실패로 끝남 | 삭제된 노드 디스크가 태그 API 에 한동안 남음 | INFRA #26 (병합 전) |

## 남은 것

- 관측 스택 #23, 경보 규칙과 Alertmanager #24, OPS 봇 배포 #25. 이 순서로 한다
- 파일 업로드(S3, Pod Identity) 시험. 12-03 14:20 기준 `mms/` 에 객체가 없다
- OpenAI 키. 없으면 AI 분석은 503 이고 Argo CD `maemusae` 는 Degraded 다
- SES SMTP 연결과 샌드박스 해제. 없으면 회원가입 인증 메일이 안 나간다
- 예산 알림 이메일 연락처가 미확인이다
- RDS 연결 수 경보 기준을 70 으로 낮춤(`max_connections` 79). 10-base apply 전까지는 80 이라 울리지 않는다
- 앱이 DB 마스터 계정을 쓴다. 앱 전용 계정으로 바꾼다
- Terraform apply 역할 권한 줄이기 #2, Config 와 Security Hub 결정 #4

## 주의

- 올리기는 13~17분(774초, 1007초)에 앱 배포 몇 분이 더 걸린다.
- 정리 워크플로는 예약 시각보다 몇 시간 늦게 돌기도 한다. 쓰고 나면 `eks.sh down` 을 직접 실행한다.
- #26 을 병합하기 전에 내리면 External Secrets 단계에서 멈출 수 있다.
- SERVICE 변경은 이슈로 요청한다.
