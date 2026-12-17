-- ops 인스턴스에 마스터 사용자(maemusae)로 한 번 실행한다. 실행 방법은 docs/architecture.md "ops DB 역할 만들기"
-- 다시 실행해도 같은 상태가 된다. 비밀번호 없는 역할이라 IAM 토큰으로만 로그인한다
-- 예전 incident, security DB 와 그 역할(incident_app, incident_owner, security_app)은 건드리지 않는다. IAM 정책이 없어 접속할 수 없고, 삭제는 따로 한다
\set ON_ERROR_STOP on

-- watchnyang_owner: watchnyang DB 와 스키마의 소유자. OPS migrate Job 만 쓴다. 테이블 권한은 이 Job 이 테이블마다 준다
-- ingest_app: 통합 API(ops-api). infra_incident, security 에 쓰는 앱 계정은 이것뿐이다
-- worker_app: 분석과 보고서(ops-worker). infra_incident, security 는 읽기만 하고 langgraph 체크포인트만 직접 쓴다
-- web_app: 와치냥 Web. 읽기만 한다
-- litellm_app: 가상 키, 예산, 사용량. LiteLLM 이 시작할 때 스스로 마이그레이션해서 소유자로 접속한다
SELECT format('CREATE ROLE %I LOGIN', r)
FROM unnest(ARRAY['watchnyang_owner', 'ingest_app', 'worker_app', 'web_app', 'litellm_app']) AS r
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r)\gexec

GRANT rds_iam TO watchnyang_owner, ingest_app, worker_app, web_app, litellm_app;

-- max_connections 79 를 나눠 쓴다. 배포 중 새 Pod 와 옛 Pod 가 함께 떠 있는 때의 최대치이고 합이 58 이다
ALTER ROLE watchnyang_owner CONNECTION LIMIT 2;
ALTER ROLE ingest_app CONNECTION LIMIT 16;
ALTER ROLE worker_app CONNECTION LIMIT 12;
ALTER ROLE web_app CONNECTION LIMIT 8;
ALTER ROLE litellm_app CONNECTION LIMIT 20;

-- CREATE DATABASE 는 IF NOT EXISTS 가 없고 트랜잭션 블록 안에서 돌 수 없어 \gexec 로 없을 때만 실행한다
SELECT format('CREATE DATABASE %I', d)
FROM unnest(ARRAY['watchnyang', 'litellm']) AS d
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = d)\gexec

\c watchnyang
-- 소유자는 rds_superuser 가 아니라 확장을 만들 수 없어서 마스터가 미리 만든다
CREATE EXTENSION IF NOT EXISTS vector SCHEMA public;
CREATE EXTENSION IF NOT EXISTS pg_trgm SCHEMA public;

-- 소유자를 바꾸거나 그 역할의 스키마를 만들려면 maemusae 가 그 역할의 멤버여야 한다(PG16 부터).
-- 이 역할들은 rds_iam 멤버라서 maemusae 가 멤버로 남으면 RDS 가 maemusae 의 비밀번호 로그인을 막는다.
-- 중간에 실패해도 멤버로 남지 않게 한 트랜잭션에서 주고 거둔다
BEGIN;
GRANT watchnyang_owner, litellm_app TO maemusae;

ALTER DATABASE watchnyang OWNER TO watchnyang_owner;
ALTER DATABASE litellm OWNER TO litellm_app;
REVOKE CONNECT, TEMPORARY ON DATABASE watchnyang FROM PUBLIC;
REVOKE CONNECT ON DATABASE litellm FROM PUBLIC;
-- maemusae 도 넣는다. 빼면 이 파일을 다시 실행할 때 위의 \c 가 막힌다
GRANT CONNECT ON DATABASE watchnyang TO maemusae, watchnyang_owner, ingest_app, worker_app, web_app;
GRANT CONNECT ON DATABASE litellm TO litellm_app;

SELECT 'ALTER SCHEMA incident RENAME TO infra_incident'
WHERE EXISTS (SELECT FROM pg_namespace WHERE nspname = 'incident')
  AND NOT EXISTS (SELECT FROM pg_namespace WHERE nspname = 'infra_incident')\gexec

CREATE SCHEMA IF NOT EXISTS infra_incident AUTHORIZATION watchnyang_owner;
CREATE SCHEMA IF NOT EXISTS security AUTHORIZATION watchnyang_owner;
CREATE SCHEMA IF NOT EXISTS langgraph AUTHORIZATION watchnyang_owner;
GRANT USAGE ON SCHEMA infra_incident, security TO ingest_app, worker_app, web_app;
GRANT USAGE ON SCHEMA langgraph TO worker_app;

REVOKE watchnyang_owner, litellm_app FROM maemusae;
COMMIT;

-- watchnyang_owner 는 정하지 않는다. 마이그레이션이 스키마마다 접속하면서 직접 정한다
ALTER ROLE ingest_app IN DATABASE watchnyang SET search_path = infra_incident, security, public;
ALTER ROLE worker_app IN DATABASE watchnyang SET search_path = infra_incident, security, langgraph, public;
ALTER ROLE web_app IN DATABASE watchnyang SET search_path = infra_incident, security, public;
