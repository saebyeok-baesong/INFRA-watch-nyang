# 관측

| 화면 | AWS(EKS) | 로컬 데모(OPS) |
| --- | --- | --- |
| Grafana | **아직 없음** | `http://localhost:13000` |
| Prometheus | **아직 없음** | `http://localhost:19090` |
| Alertmanager | **아직 없음** | `http://localhost:19093` |
| Traefik 지표(트래픽) | `verify.sh tunnel traefik-metrics` | 없음 |
| api 지표 | `verify.sh tunnel api-metrics` | 데모 api |
| 앱 로그 | `kubectl -n maemusae logs deploy/api` | Grafana Explore |
| RDS 경보, 예산 | CloudWatch, Budgets 콘솔(서울 리전) | 없음 |

## Sub-features

- `obs-traefik` 진입점 트래픽 지표를 본다.
- `obs-api` api 요청 수와 응답 시간 지표를 본다.
- `obs-logs` api 의 JSON 로그를 본다.
- `obs-grafana-demo` 로컬 데모 대시보드를 본다.

## How to get to it (user POV)

- EKS 지표는 위 표의 `tunnel` 명령을 켜고 브라우저로 연다.
- 로컬 데모는 OPS 레포에서 `demo/up.sh`, 끝나면 `demo/down.sh`. Docker 메모리 4GB 이상, SERVICE 레포가 옆에 있어야 한다.

## Driving it with verify.sh

- **지표.** `verify.sh observe` 의 `traefik metrics`, `api metrics` 가 `ok` 다.
- **트래픽 확인.** `tunnel traefik-metrics` 를 켜고 `curl -s localhost:9100/metrics | grep traefik_entrypoint_requests_total`. 사이트를 한 번 연 뒤 값이 는다.
- **로그.** `kubectl -n maemusae logs deploy/api --since=10m`

## Gotchas

- 지표는 나오지만 모으는 Prometheus 가 EKS 에 없다. Pod 가 다시 뜨면 값이 0 부터다.
- 데모 Grafana 는 로그인 없이 Admin 으로 열린다. 운영에 그 설정을 복사하지 않는다.
- 로컬 데모는 이 스킬을 만들 때 실행하지 않았다. 주소는 OPS `demo/README.md` 에서 옮겼다.
- 운영 Grafana 의 접속 주소와 권한은 정하지 않았다.
