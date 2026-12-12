-- service 인스턴스에 마스터 사용자(maemusae)로 한 번 실행한다. 실행 방법은 docs/architecture.md "service DB 역할 만들기"
-- 다시 실행해도 같은 상태가 된다. 비밀번호 없는 역할이라 IAM 토큰으로만 로그인한다. 매무새 api 가 쓰는 service DB 는 건드리지 않는다
\set ON_ERROR_STOP on

-- litellm_app: 매무새 LiteLLM 의 가상 키, 예산, 사용량. LiteLLM 이 시작할 때 스스로 마이그레이션해서 소유자로 접속한다
SELECT 'CREATE ROLE litellm_app LOGIN'
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'litellm_app')\gexec
GRANT rds_iam TO litellm_app;
-- max_connections 79 를 매무새 api 와 나눠 쓴다
ALTER ROLE litellm_app CONNECTION LIMIT 20;

SELECT 'CREATE DATABASE litellm'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'litellm')\gexec

-- 소유자를 바꾸려면 maemusae 가 그 역할의 멤버여야 한다. 멤버로 남으면 RDS 가 maemusae 의 비밀번호 로그인을 막아서
-- 매무새 api 가 멈춘다. 중간에 실패해도 남지 않게 한 트랜잭션에서 주고 거둔다
BEGIN;
GRANT litellm_app TO maemusae;
ALTER DATABASE litellm OWNER TO litellm_app;
REVOKE CONNECT ON DATABASE litellm FROM PUBLIC;
GRANT CONNECT ON DATABASE litellm TO litellm_app;
-- PUBLIC 의 기본 CONNECT 를 거두어 litellm_app 이 매무새 데이터에 접속하지 못하게 한다. 소유자인 maemusae 는 그대로 접속한다
REVOKE CONNECT ON DATABASE service FROM PUBLIC;
REVOKE litellm_app FROM maemusae;
COMMIT;
