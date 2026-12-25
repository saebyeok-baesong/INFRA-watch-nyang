# 인프라 결정 기록

이 문서는 인프라에서 정한 것과 그 이유를 모읍니다. 구조 설명은 [아키텍처와 Terraform 대응](architecture.md)에, 지금 상태는 [개발 현황](status.md)에 있습니다.

## 결정을 더하는 방법

1. 결정을 담은 PR 에서 이 문서도 고칩니다.
2. 상시 규칙이면 "운영 결정" 표에 행을 더하거나 고칩니다. 행에는 결정과 다시 볼 조건을 적습니다.
3. 날짜가 중요한 결정이면 "결정 이력" 표에 날짜, 결정, 이유, PR 을 적습니다.
4. 결정을 뒤집으면 예전 행을 지우지 말고 새 행에 무엇을 왜 바꿨는지 적습니다.

## 결정 이력

PR 의 Why 단락에서 옮겼습니다. 번호는 INFRA-watch-nyang PR 입니다.

| 날짜 | 결정 | 이유 | PR |
| --- | --- | --- | --- |
| 2026-11-25 | Terraform apply 역할 권한은 보안팀 합의대로 줄인다. 스케줄 job(`eks`)용 역할을 따로 두고 IAM 역할을 만들지 못하게 한다. `maemusae-*` 이름과 `Project=maemusae` 태그 조건, permission boundary 를 쓴다 | 승인 없는 스케줄 job 이 PowerUser 와 IAMFull 을 갖는다 | issue #2 (구현 전) |
| 2026-12-02 | 월 예산 경보를 275 USD 로 둔다 | 지원금 40만 원 기준 | #21 |
| 2026-12-08 | 코어타임 정리를 EventBridge 가 정시에 부른다. 주말에는 올리지 않는다 | GitHub Actions cron 이 하루 48번이 아니라 1~4번만 돌아 17:30 종료를 보장하지 못했다 | #30 |
| 2026-12-08 | 와치냥을 전용 ops 노드와 `watchnyang` 네임스페이스에 두고 NetworkPolicy 를 강제한다 | 매무새 app 노드가 죽어도 장애를 알리고 롤백할 봇은 살아 있어야 한다 | #32 |
| 2026-12-09 | incident DB 소유 계정과 앱 계정을 나눈다 | 앱 계정이 소유자면 INSERT 만 허용한 규칙을 스스로 되돌릴 수 있다 | #40 |
| 2026-12-09 | OpenAI 실제 키는 LiteLLM 만 갖고, 서비스는 예산이 걸린 가상 키로 부른다 | 실제 키가 서비스마다 퍼지지 않게 한다 | #41 |
| 2026-12-09 | Argo CD admin 비밀번호를 Secrets Manager 값으로 고정하고 `eks.sh connect` 로 접속한다 | 클러스터를 매일 새로 만들어 접속 정보가 그때마다 바뀐다 | #46 |
| 2026-12-09 | Reloader 로 비밀과 ConfigMap 이 바뀌면 Pod 를 다시 띄운다 | 환경 변수는 Pod 가 뜰 때만 읽힌다 | #48 |
| 2026-12-09 | image-PR App 의 PR 이 자기 이미지 줄과 설정 파일만 바꾸면 자동 병합한다 | SERVICE 를 병합하면 사람 손 없이 배포되게 한다 | #50 |
| 2026-12-13 | 퍼블릭 2c 를 더하고 NAT 와 와치냥 노드를 2c 로 옮긴다 | 감시하는 쪽과 감시받는 쪽이 모두 2a 에 있으면 2a 가 멈출 때 알릴 쪽도 멈춘다 | #58 |
| 2026-12-13 | 와치냥의 DB 쓰기를 통합 API 하나로 모으고 프로그램마다 DB 계정을 나눈다 | 서비스 계정 하나가 장애 DB 와 보안 DB 에 모두 쓸 수 있었다 | #59 |
| 2026-12-13 | Alertmanager 가 멈추면 AWS(CloudWatch)에서 알린다 | 클러스터 안 경보가 모두 Alertmanager 를 거쳐, 그것이 멈추면 경보가 조용히 끊긴다 | #63 |
| 2026-12-13 | 매무새가 자기 LiteLLM 을 쓴다 | 와치냥이 멈추면 매무새 AI 분석도 멈췄다 | #67 |
| 2026-12-13 | Argo CD 앱을 서비스마다 다른 AppProject(`maemusae`, `watchnyang`, `platform`)에 둔다 | 한 앱의 매니페스트 실수가 다른 서비스나 클러스터 설정을 바꿀 수 있었다 | #68 |
| 2026-12-13 | Loki 가 로그를 15분 남짓마다 S3 에 올린다 | 기본값이면 노드가 죽을 때 최대 2시간 치 로그가 사라진다 | #69 |
| 2026-12-13 | kube-bench 로 노드 설정을 매일 검사해 통합 API 로 보낸다 | 보안 일일 보고에 노드 설정 문제가 빠져 있었다 | #70 |
| 2026-12-14 | 서비스마다 자기 비밀만 읽는 역할로 비밀을 가져오고, External Secrets 컨트롤러의 직접 읽기 권한을 뺀다 | 서비스별 비밀 분리를 IAM 에서 강제한다 | #73, #75 |
| 2026-12-14 | 매무새 `api`, `web` 은 실제로 부르는 곳에서 오는 연결만 받는다 | NetworkPolicy 로 닿는 범위를 줄인다 | #74 |
| 2026-12-14 | 매무새를 `maemusae.watchnyang.click` 으로 옮긴다 | `watchnyang.click` 은 와치냥 Web 자리다 | #83 |
| 2026-12-16 | 가드레일은 와치냥 LiteLLM 에만 붙인다 | 보안팀과 합의했다. 처음 안은 LiteLLM 마다 하나였다 | #85 |
| 2026-12-16 | 클러스터 관리자가 아닌 팀원은 쿠버네티스 그룹만 받고, 권한은 gitops 의 Role 이 정한다. 풀스택은 `ops-api` 포트포워딩만 받는다 | 네임스페이스 Edit 정책은 같은 네임스페이스의 Secret(LLM 키, DB 접속 정보, 호출자 토큰)까지 읽게 한다 | #88 |
| 2026-12-16 | 풀스택이 Postman 으로 쓰는 토큰은 장애 조회(`GET /api/v1/incidents/{id}`)만 허용한다 | 기존 호출자 토큰을 나눠 주면 장애 접수와 조치 기록까지 할 수 있다. 알림 접수는 LLM 비용, Discord 알림, 롤백으로 이어진다 | #89, OPS #27 |
| 2026-12-17 | 클러스터를 코어타임 밖에도 계속 띄워 둘 수 있게 저장소 변수 `EKS_ALWAYS_ON` 을 둔다. 값은 끝낼 KST 시각이고, 2026-12-17 부터 12-28 까지 켠다(`2026-12-29T00:00`) | 정리 경로(GitHub 예약 실행, EventBridge 17:30, 22:30)가 모두 `eks.yml` 의 `sweep` 을 거쳐 한 곳에서 막을 수 있다. `EKS_HOLD_UNTIL` 은 그날 22:00 까지만 늘린다. 끝 시각을 값에 넣어 끄는 것을 잊어도 크레딧이 계속 나가지 않게 한다. 예상 비용은 시간당 약 0.5 달러, 12-17 17:30 부터 12-29 00:00 까지 약 135 달러(데이터 전송, LLM 호출 제외)이고, 크레딧은 200 달러 중 34 달러를 썼다 | #91 |
| 2026-12-21 | 매무새 ALB 에 붙일 WAF 를 만들고 모든 규칙을 기록만 하게 시작한다 | 공통 규칙은 8KB 가 넘는 본문을 막아 문서 올리기가 실패할 수 있다. 로그로 정상 요청이 걸리는 규칙을 찾아 예외를 둔 뒤 차단으로 바꾼다 | SERVICE #26 |
| 2026-12-21 | 풀스택 토큰으로 장애 목록, 장애 한 건(AI 보고서 본문, 진행 기록), 일일 보고를 읽는다. 여전히 읽기만 한다 | 와치냥 웹 화면이 OPS 데이터를 읽어야 한다 | #101, #102, OPS #33, #34 |
| 2026-12-21 | 보고서 초안, 수정본, 승인 기록과 사람 검토 내용(원인, 사용자 영향, 재발 방지, AI 판단 검토)은 와치냥 웹 DB 에 두고, 인프라 일일 보고서 초안은 웹 백엔드가 만든다. OPS 는 읽기 API 로 재료만 낸다 | 풀스택과 정했다. 웹의 승인 흐름(여러 단계 승인자, 반려, 수신자)은 OPS `inf_report` 에 맞지 않고, OPS 에 두면 웹 토큰에 쓰기를 열어야 한다 | #103 |
| 2026-12-21 | 매무새 api 의 로그, 트레이스, 지표를 OTel SDK 로 통합 API(`/otlp`)에 보낸다. 통합 API 는 DB 에 먼저 쓰고 지표만 Prometheus OTLP 수신기로 넘긴다. Alloy 는 거치지 않는다 | 1분 요약처럼 필드를 늘릴 때마다 세 저장소를 고치지 않는다. Loki 는 14일 뒤 근거가 사라지고 트레이스가 없다. Prometheus 가 OTLP 를 직접 받는다 | #108, #109, SPEC #14 |
| 2026-12-21 | `inf_telemetry` 는 받은 날로 파티션을 나누고 30일 보관한다. 만들고 지우기는 소유자 계정의 CronJob `ops-partitions` 가 매일 한다 | 앱 계정(`ingest_app`)에 표를 지울 권한을 주지 않는다. 사흘 앞까지 만들어 두어 하루 이틀 빠져도 수신이 멈추지 않는다 | #107 |
| 2026-12-21 | 매무새 OTLP 로그는 보안팀이 마스킹을 확인할 때까지 `OTEL_LOGS_EXPORTER=none` 으로 둔다. 트레이스는 100% 보낸다. `service.version` 은 이미지 digest 앞 12자다 | 마스킹은 매무새와 통합 API 가 같은 규칙으로 두 번 하지만 규칙 확인은 보안팀 몫이다. `APP_COMMIT` 은 배포 설정에 없다 | #109 |
| 2026-12-22 | #122 의 ops-api 전용 ALB 를 되돌려 ALB 를 `watchnyang` 하나로 합친다. 매무새와 ops-api 는 IngressGroup `watchnyang` 으로 같은 ALB 를 쓰고, WAF 도 매무새 ACL 하나에서 Host 가 `ops-api.watchnyang.click` 인 요청만 등록한 IP 와 요청 수로 막는다 | 입구를 하나로 본다. ALB 하나 값이 줄고, 코어타임 운영으로 ALB 는 어차피 매일 새로 만든다. 받아들인 위험: 매무새 사용자를 위해 HTTP 80 을 열고 https 로 넘기므로, ops-api 를 http 로 잘못 부르면 토큰이 한 번 평문으로 지난다. 보내는 쪽은 https 만 쓴다 | #122 되돌림 |
| 2026-12-22 | 입구 ALB 와 WAF ACL 의 이름을 `watchnyang-edge` 로 바꾼다. `load-balancer-name` 은 ALB 를 만들 때만 쓰이고 ALB 는 IngressGroup 에 속하므로 IngressGroup 도 `watchnyang-edge` 로 바꿔 새 ALB 를 만든다. ACL 은 이름을 바꿀 수 없어 새로 만들어 옮긴 뒤 옛 `maemusae-alb` 를 지운다 | 같은 입구가 매무새와 통합 API 를 함께 지키므로 한 서비스의 이름을 달지 않는다. 받아들인 위험: 옛 ALB 가 지워지고 새 ALB 의 DNS 가 퍼질 때까지 매무새가 약 2분 멈춘다(#140 전환 때 17:56:55–17:58:38 KST). 클러스터, VPC, RDS 같은 다른 자원의 `var.name="maemusae"` 접두사는 그대로 둔다 | #140 |
| 2026-12-24 | Alertmanager 가 Discord 로 보내는 모든 경보를 통합 API 의 전용 주소로도 보내 `inf_alert` 에 남긴다. RDS 이벤트와 CloudWatch 경보(Lambda)는 넣지 않는다 | 장애로 접수하지 않는 경보는 Discord 메시지와 7일치 Prometheus 기록뿐이라 나중에 근거로 조회하거나 셀 수 없다. 장애 접수 주소는 모르는 경보도 AI 로 분석하므로 나눈다 | - |

## 운영 결정

처음 정리는 2026-11-25 입니다. 도메인과 Watchdog 행은 2026-12-16 에 지금 상태로 고쳤습니다.

| 항목 | 결정 | 다시 볼 때 |
| --- | --- | --- |
| 가용 영역 | 매무새(app 노드)는 2a, ALB 는 2a 와 2c 에 걸치고, 와치냥(ops 노드)과 관측(platform 노드), NAT 는 2c 에 둔다. 2a 가 멈춰도 와치냥이 Discord 로 알릴 수 있게 한다. 2c 가 멈추면 매무새의 메일과 AI 분석이 안 된다. 매무새가 밖으로 보내는 트래픽에는 AZ 간 전송 요금이 붙는다 | 운영 트래픽을 받을 때 NAT 를 2a 에도 두고 app 노드를 2c 에도 둔다 |
| NAT | NAT Gateway 는 코어타임에만, EIP 는 상시. 서울 단가(Pricing API 조회값)는 NAT $0.059/h, 공인 IPv4 $0.005/h 다. 상시면 월 약 $46.7, 코어타임 NAT(평일 22일 x 4시간) + 상시 EIP 면 월 약 $8.8 이다. 데이터 처리 요금은 뺀 값이다. 출구 IP 는 EIP 가 붙잡고 있어 매일 같다. NAT 를 상시로 둔 사례(nerd-nam)는 EKS 와 NLB 를 남기는 구조였고, 여기는 EKS 를 매일 지워서 해당하지 않는다 | 코어타임 밖에 노드나 다른 private 리소스가 외부로 나가야 하면 NAT 를 10-base 로 옮긴다 |
| 코어타임 | 평일 13:40-17:30 KST. EKS 생성에 15분 안팎이 걸려 14:00 부터 쓸 수 있게 일찍 올린다. 정리 cron 이 30분마다 돌아 17:35 전후에 내려간다 | 팀 일정이 바뀌면 `eks.sh` 의 `UP_AT`, `CORE_END` 와 `eks.yml` 의 올리기 cron, Decide action 의 비교 문자열을 함께 바꾼다 |
| 도메인 | `watchnyang.click`(Route53 영역 `Z09189762Q0STGW9W606H`)을 쓴다. 변수 `route53_zone_id`, `ses_domain` 이 채워져 ExternalDNS, SES 도메인과 DKIM, ACM 인증서가 있다(#15, #17). 매무새는 `maemusae.watchnyang.click` 으로 옮겼고(#83), `watchnyang.click` 은 와치냥 Web 자리로 비워 둔다 | 와치냥 Web 을 배포할 때 `watchnyang.click` 을 연결한다 |
| CloudTrail | 2026-11-25 에 계정에서 `describe-trails --include-shadow-trails`(ap-northeast-2)로 확인한 결과 trail 이 없다. 이 trail 이 첫 trail 이라 관리 이벤트 사본 과금이 없다 | 다른 팀이 trail 을 만들면 하나로 합친다 |
| apply 역할 권한 | PowerUser 와 IAMFull 을 유지한다 | INFRA issue #2 에서 보안팀과 합의해 줄인다 |
| approvals 롤백 | Argo CD 롤백이 아니라 INFRA PR merge 로 되돌린다. GitHub App 을 둘로 나눈다. image-PR App 은 CI 가 이미지 태그 PR 을 열 때, 롤백 App 은 클러스터 안 approvals 봇이 쓴다. Discord 승인이 PR 리뷰를 대신하므로 롤백 App 만 `main` ruleset 우회 목록에 넣는다. 설치 범위, 권한, 키 보관은 README 의 GitHub 설정 체크리스트대로 한다. image-PR App 은 아직 만들지 않았다 | 우회 범위를 넓히거나 다른 주체를 우회 목록에 넣을 때. 보안팀 리뷰를 거친다 |
| 승인 역할 | Discord 승인자는 처음에 풀스택, 인프라, 보안팀 역할이다. 역할 ID 는 비밀이 아니라 OPS 설정이고, `maemusae/discord` 에는 봇 토큰만 둔다 | 승인자를 좁힐 때 OPS 설정만 바꾼다 |
| ECR 저장소 | `web`, `api` 는 SERVICE-maemusae, `ops` 는 OPS, 와치냥 Web 의 프론트엔드 `ops-web` 과 백엔드 `ops-web-api` 는 SERVICE-watch-nyang 이 push 한다. migrate Job 은 api 이미지를 쓴다. OPS 는 이미지 하나에 진입점 api, worker, approvals 를 둔다 | OPS 가 이미지를 나누면 `ecr_repositories` 에 줄을 더한다 |
| 보안 스캔 결과 | S3 `maemusae-private-<계정 ID>` 의 `security-scans/` 에 올리고 90일 보관한다. 키 형식과 역할은 위 "보안 스캔 업로드" | 보관 기간이나 올리는 저장소가 바뀔 때 |
| Redis | ElastiCache 가 아니라 클러스터 안 StatefulSet. Terraform 에 없다. 클러스터를 매일 지우므로 장애 큐 데이터가 그때 사라지는 것을 받아들인다 | 큐 데이터를 하루 넘게 보존해야 할 때 ElastiCache 나 10-base 의 영속 저장소를 검토한다 |
| DB 서브넷 | RDS 는 DB 전용 서브넷 2a, 2c 에 둔다. 라우팅 테이블에 기본 경로가 없어 NAT 나 IGW 로 나갈 수 없다. RDS 보안 그룹은 DB 마다 따로이고, 그 DB 를 쓰는 노드그룹(service 는 app, ops 는 ops)에서 오는 5432 만 받는다 | RDS 가 외부(예: S3 내보내기)에 닿아야 할 때 VPC endpoint 를 DB 라우팅 테이블에 더한다 |
| RDS AZ | RDS 는 쓰는 노드와 같은 AZ 에 둔다. service 는 2a, ops 는 2c 다. ops 는 2026-12-14 에 2a 에서 옮겼다(`docs/runbooks/rds-az-move.md`). 서브넷 그룹은 2a, 2c 를 유지하고 Multi-AZ 는 끈다 | 노드그룹의 AZ 를 바꿀 때 RDS 도 함께 옮긴다 |
| RDS 이벤트 | DB 2개의 availability, failover, failure, low storage, maintenance, notification, recovery 이벤트를 CloudWatch 경보와 같은 alerts 주제로 보낸다. 같은 계정 RDS 는 주제 기본 정책으로 게시할 수 있어 주제 정책을 두지 않는다 | 주제를 암호화하거나 다른 계정 RDS 를 받을 때 주제 정책을 더한다 |
| 경보 알림 | alerts 주제를 메일과 Discord 로 함께 받는다. Lambda(Python 3.13, arm64)가 RDS 이벤트와 CloudWatch 경보를 웹훅에 보낸다. Alertmanager 와 Lambda 는 같은 모양(등급과 무슨 일, 영향, 할 일, 발생 시각, 경보 이름)으로 보낸다. 문구는 직접 만든 규칙의 `summary`, `impact`, `action`, CloudWatch 의 `alarm_description`, 기본 규칙용 Alertmanager 템플릿, Lambda 의 `RDS_EVENTS` 에 있다. 웹훅 URL 은 `maemusae/discord-alerts-webhook` 에 두고 실행 중에 읽는다. Discord 에는 사람이 손댈 알림만 보낸다. RDS 정지, 시작(0087, 0088), 정지 7일을 넘겨 스스로 켜짐(0154, sweep 이 다시 끈다)은 보내지 않는다. 재시작, 복구(0006, 0020, 0021)는 그 DB 의 마지막 전원 기록이 정지이거나 시작한 지 5분이 안 됐으면(`rds:DescribeEvents` 로 확인) 켜는 중으로 보고 버린다. 켜져 있던 DB 가 스스로 재시작했을 때만 보낸다. 확인에 실패하면 보낸다. CloudWatch 경보는 ALARM 과 ALARM 에서 풀린 OK 만 보내고, 데이터 없음과 데이터 없음에서 바뀐 OK(DB, 클러스터를 켜고 끌 때)는 버린다. 경보 메시지에는 설명, 지금 값, KST 시각을 적는다 | 메일은 필터 없이 모두 받는다. Discord 에서 버린 알림을 찾을 때는 메일을 본다 |
| RDS 대수 | service, ops 2개. ops 안에 watchnyang, litellm DB 가 있다. 두 대 모두 `eks.sh` 가 코어타임에만 켠다. 서울 단가 db.t4g.micro $0.025/h, gp3 $0.131/GB-월 기준 20GB 면 한 대에 상시 월 약 $20.9, 코어타임(평일 22일 x 4시간)이면 월 약 $4.8 이라 두 대 합쳐 약 $9.6 이다. 정지 중에도 저장 공간 요금은 나간다. 앱이 클러스터 안에서만 돌아서 코어타임 밖에는 DB 를 쓰는 곳이 없다. 탈퇴 계정 정리도 클러스터 안 CronJob 으로 옮겼다. 한 대로 합치지 않는 이유는 장애 격리(감시자와 감시 대상), 침해 경계(서비스 쪽에서 ops 자산으로 가는 경로 차단), 부하 분리(pgvector, 집계가 서비스 OLTP 를 방해하지 않게)다 | 코어타임 밖에도 DB 를 써야 하는 일이 생기면 `eks.sh` 의 `DBS` 에서 그 DB 를 뺀다 |
| ops DB 인증 | 비밀번호 없이 IAM DB 인증으로만 접속한다. OPS 프로그램마다 서비스 계정과 DB 역할을 따로 두어, 뚫린 프로그램이 닿는 데이터를 줄인다. `infra_incident`, `security` 에 쓰는 앱 역할은 `ingest_app` 하나이고 `ops-api` 만 쓴다. 역할과 DB 는 `terraform/sql/ops-db-roles.sql` 로 만든다 | 다른 앱이 ops 에 붙을 때 역할과 정책을 같은 방식으로 더한다 |
| 와치냥 Web 시연 DB | ops 인스턴스에 `watchnyang_web_demo` 를 따로 둔다. 일일 보고서는 날짜마다, 긴급 보고서는 사건 번호마다 한 건만 저장돼서 시연 보고서가 있으면 실제 보고서가 만들어지지 않는다. 웹 코드가 IAM 토큰을 만들지 않아 비밀번호로 접속한다 | 웹이 통합 API 를 조회만 하는 동안(2026-12-25)은 시연 DB 를 그대로 쓴다. `WATCH_LOG_DATASET=demo` 라 보고서에 섞이지 않는다. 전날 지표를 저장하는 `app.features.ops.daily` 작업은 돌리지 않는다. 운영 보고서를 만들게 되면 운영 DB 를 따로 만든다 |
| S3 | public, private 2개. 공개 업로드는 public, 나머지는 private 의 접두사로 나눈다. 위 "S3 버킷" | 접두사마다 다른 암호화 키나 복제가 필요해지면 버킷을 나눈다 |
| 노드 접속 | SSH 키와 22 포트 없이 SSM Session Manager 로만 들어간다. 노드 역할에 `AmazonSSMManagedInstanceCore` 를 붙였다 | - |
| Prometheus 데이터 | 10-base 의 상시 EBS(2c, 20GiB)에 남겨 날짜를 넘어 지표를 비교한다. Alertmanager silence 와 Grafana 에서 손으로 고친 내용은 여전히 매일 사라진다. 대시보드는 gitops 코드로 관리한다 | 보존 기간이 늘어 20GiB 가 모자라면 `prometheus_volume.size_gib` 를 늘린다 |
| Watchdog | Alertmanager 의 Watchdog(늘 울리는 생존 신호)을 2분마다 SNS 주제 `maemusae-alertmanager-heartbeat` 에 게시하고, 20분 동안 게시가 없으면 CloudWatch 경보가 alerts 주제로 알린다(`10-base/heartbeat.tf`, #63). 밤과 주말의 거짓 경보는 `eks.sh up` 이 경보 동작을 켜고 `down` 이 끄는 것으로 막는다. 처음(#43)에는 외부 신호를 두지 않기로 했으나, 경보가 모두 Alertmanager 를 거쳐 그것이 멈추면 아무 경보도 오지 않아서 바꿨다 | Discord 웹훅이 깨진 것은 잡지 못한다. 클러스터를 상시로 운영하면 `eks.sh` 의 켜고 끄기를 뺀다 |
| 와치냥 배치 | 와치냥(OPS, Redis, LiteLLM, 와치냥 Web)은 `watchnyang` namespace 로 ops 노드(t4g.large, 2c, `role=ops` taint)에 따로 둔다. 매무새 app 노드가 죽어도 장애 대응 봇이 살아 있다. 관측 스택은 platform 노드에 둔다. NAT 도 2c 에 있다. RDS ops 도 2c 라 2a 전체가 멈춰도 와치냥은 자기 DB 를 쓴다 | 코어타임 EC2 가 2대에서 3대로 는다 |
| 와치냥 웹의 통합 API 조회 경로 | 배포한 웹(`web-api`)은 클러스터 안 주소 `ops-api.watchnyang.svc:8000` 으로 부르고 NetworkPolicy 가 허용한다(2026-12-25). 배포 전 개발 확인은 `ops-api.watchnyang.click` 의 GET 조회 주소를 쓴다(2026-12-23). ALB 는 조회 경로만 GET 으로 열고, WAF 는 이미 있는 ops-api 등록 IP 규칙으로 등록한 IP 만 통과시킨다. 응답에 가려지지 않은 값이 남을 수 있어(SPEC events-logs-read) 인터넷에 열되 IP 와 fullstack 토큰 두 겹으로 막는다 | 배포한 웹에서 조회를 확인하면 밖으로 연 조회 경로를 닫는다(SERVICE-watch-nyang #5). 그 전에 개발 IP 가 바뀌면 CI 변수 `OPS_API_ALLOWED_CIDRS` 를 고쳐 10-base 를 apply 한다 |
