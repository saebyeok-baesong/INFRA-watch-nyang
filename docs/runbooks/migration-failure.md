# 런북: 매무새 DB 마이그레이션 실패

매무새(SERVICE)를 배포할 때 Argo CD 가 `migrate` Job(`alembic upgrade head`)을 api, web 보다 먼저 돌린다(`gitops/maemusae/templates/migrate.yaml`, sync-wave 0). 이 문서는 그 Job 이 실패했거나, 마이그레이션 뒤 앱이 깨졌을 때 스키마 상태를 확인하고 되돌리는 순서다.

## 먼저 알아 둘 것

- **실패한 마이그레이션은 보통 스키마를 바꾸지 않는다.** SERVICE 의 `backend/alembic/env.py` 는 아직 적용하지 않은 리비전을 모두 **한 트랜잭션**으로 돌린다. PostgreSQL 은 DDL 도 트랜잭션 안에서 되돌리므로, 중간에 실패하면 그 배포의 리비전이 모두 취소된다. Job 이 10분 제한(`activeDeadlineSeconds: 600`)에 걸려 죽어도 연결이 끊기며 같은 식으로 취소된다.
- **migrate 가 실패하면 api, web 은 바뀌지 않는다.** 이전 버전 Pod 가 그대로 서비스한다. 급한 장애는 아니다.
- **스키마가 일부만 바뀐 상태는 이럴 때 생긴다.**
  1. 트랜잭션 밖에서 도는 명령이 있는 리비전 (`CREATE INDEX CONCURRENTLY`, `op.get_context().autocommit_block()`). 2026-12-08 기준 리비전 22개에는 없다. 새로 넣을 때 이 문서를 다시 본다
  2. **마이그레이션은 성공했는데 그 뒤 새 api 가 깨진 경우.** 가장 흔하고 위험하다. DB 는 새 스키마, 앱을 되돌리면 옛 코드가 새 스키마를 만난다
  3. 사람이 DB 를 직접 고친 경우
- **와치냥의 롤백 버튼은 `images.yaml` 만 되돌린다. DB 는 되돌리지 않는다.** 직전 배포에 새 리비전이 있었으면 롤백을 승인하기 전에 아래 3단계를 먼저 본다.

## 1. 상태 확인 (5분)

Job 과 Argo CD 상태

```bash
kubectl -n maemusae get job migrate
kubectl -n maemusae logs job/migrate --tail=100
kubectl -n argocd get application maemusae \
  -o jsonpath='{.status.operationState.phase}{"\n"}{.status.operationState.message}{"\n"}'
```

DB 에 실제로 적용된 리비전. 지금 떠 있는 api(이전 이미지)는 새 리비전 파일을 모를 수 있어 `alembic current` 대신 표를 직접 읽는다

```bash
kubectl -n maemusae exec deploy/api -- python -c "import os, sqlalchemy as s; e = s.create_engine(os.environ['DATABASE_URL']); print(e.connect().execute(s.text('select version_num from alembic_version')).all())"
```

배포하려던 이미지의 마지막 리비전(head). SERVICE 저장소에서 그 이미지의 커밋으로 확인한다

```bash
git -C SERVICE-watch-nyang checkout <이미지 커밋>
cd SERVICE-watch-nyang/backend && uv run alembic heads && uv run alembic history -r <DB 리비전>:heads
```

## 2. 어느 상황인지 고른다

| # | 상황 | 판단 기준 | 조치 |
|---|---|---|---|
| A | Job 실패, 스키마 그대로 | DB 리비전 = 이전 배포의 head | 로그로 원인을 찾아 SERVICE 에서 고친다. 새 이미지가 나오면 `images.yaml` PR 로 다시 배포. **롤백할 필요 없다** |
| B | Job 실패, 리비전이 중간 | DB 리비전이 이전 head 와 새 head 사이 | 트랜잭션 밖 명령이 있던 리비전이다. 그 리비전이 만든 객체(인덱스 등)를 확인하고, SERVICE 담당과 함께 남은 것을 지우거나 그 리비전부터 다시 돌린다 |
| C | Job 성공, 새 api 장애 | DB 리비전 = 새 head | 3단계로 간다 |
| D | 데이터가 지워지거나 망가짐 | 행 수, 값이 이상함 | 4단계 (시점 복원) |

## 3. 마이그레이션 뒤 앱이 깨졌을 때 (C)

새 리비전이 무엇을 바꿨는지로 정한다.

| 새 리비전의 변경 | 이전 앱과 호환 | 조치 |
|---|---|---|
| 테이블 추가, NULL 허용 칸 추가, 인덱스 추가 | 된다 | 와치냥 롤백(이미지만 되돌림)을 승인해도 된다. DB 는 그대로 두고 다음 배포에서 다시 맞춘다 |
| 칸 삭제, 이름 변경, NOT NULL 추가, 타입 변경, 테이블 삭제 | 안 된다 | **이미지만 되돌리지 않는다.** 아래 순서 |

호환되지 않을 때

1. **앞으로 고치기(fix forward)가 먼저다.** 새 앱의 버그를 고친 이미지를 내는 쪽이 가장 안전하다.
2. 급하면 DB 를 되돌린다. 순서를 지킨다.
   1. RDS 수동 스냅샷 (`aws rds create-db-snapshot --db-instance-identifier maemusae-service --db-snapshot-identifier before-downgrade-<날짜>`)
   2. 되돌릴 리비전의 `downgrade()` 를 읽는다. **칸만 다시 만들고 값은 되살리지 않는 리비전이 있다** (예: `08755ebea028_drop_plaintext_pii_columns`). 값이 필요하면 4단계로 간다
   3. 새 이미지로 일회성 Pod 를 띄워 `alembic downgrade <이전 head>` 를 실행한다. 옛 이미지는 새 리비전 파일이 없어 downgrade 를 못 한다
   4. 그다음 `images.yaml` 을 이전 이미지로 되돌린다 (와치냥 롤백 승인 또는 PR)

## 4. 데이터를 되살려야 할 때 (D)

- RDS 자동 백업 보존 기간(7일) 안의 시점으로 **새 인스턴스에** 복원한다. 원래 인스턴스를 덮어쓰지 않는다.
- 복원본에서 필요한 데이터를 확인한 뒤, 접속 주소를 바꿀지 데이터만 옮길지 팀이 정한다. DB 접속 주소는 `gitops/maemusae/templates/secrets.yaml` 의 `db` ExternalSecret 에 있다.
- 인프라 담당과 SERVICE 담당이 함께 한다. 혼자 하지 않는다.

## 5. 다시 배포

`migrate` Job 은 `hook-delete-policy: BeforeHookCreation` 이라, 다시 동기화하면 옛 Job 을 지우고 새로 만든다.

```bash
kubectl -n argocd patch application maemusae --type merge -p '{"operation":{"sync":{}}}'
kubectl -n maemusae logs -f job/migrate
```

## 예방

- 칸 삭제, 이름 변경은 두 번에 나눠 배포한다. 1차는 새 칸을 추가하고 앱이 옛 칸과 새 칸을 모두 쓰게, 2차에서 옛 칸을 지운다. 그러면 어느 배포를 되돌려도 앱과 스키마가 맞는다.
- 리비전마다 `downgrade()` 를 쓰고, 데이터까지 되살리는지 주석에 적는다.
- 트랜잭션 밖 명령은 리비전 하나에 단독으로 둔다.
- 칸이나 테이블을 지우는 배포 전에는 RDS 수동 스냅샷을 먼저 만든다.
