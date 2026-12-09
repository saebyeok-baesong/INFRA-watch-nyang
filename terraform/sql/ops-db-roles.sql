-- ops 인스턴스에 마스터 사용자(maemusae)로 한 번 실행한다. 실행 방법은 docs/architecture.md "ops DB 역할 만들기"
-- 다시 실행해도 같은 상태가 된다. 비밀번호 없는 역할이라 IAM 토큰으로만 로그인한다
\set ON_ERROR_STOP on

DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'incident_app') THEN
    CREATE ROLE incident_app LOGIN;
  END IF;
  -- incident DB 와 테이블의 소유자. OPS migrate Job 만 이 역할로 접속한다. 앱(incident_app)의 테이블 권한은 migrate Job 이 테이블마다 준다
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'incident_owner') THEN
    CREATE ROLE incident_owner LOGIN;
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'security_app') THEN
    CREATE ROLE security_app LOGIN;
  END IF;
  -- LiteLLM 의 가상 키, 예산, 사용량. LiteLLM 이 시작할 때 스스로 마이그레이션해서 소유자로 접속한다
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'litellm_app') THEN
    CREATE ROLE litellm_app LOGIN;
  END IF;
END
$$;

GRANT rds_iam TO incident_app;
GRANT rds_iam TO incident_owner;
GRANT rds_iam TO security_app;
GRANT rds_iam TO litellm_app;

-- PG16 부터 CREATE DATABASE ... OWNER 는 실행하는 사용자가 그 역할의 멤버여야 한다.
-- 이 역할들은 rds_iam 멤버라서 maemusae 가 멤버로 남으면 RDS 가 maemusae 의 비밀번호 로그인을 막는다. 아래 \c 전에 거둔다
GRANT incident_app TO maemusae;
GRANT incident_owner TO maemusae;
GRANT security_app TO maemusae;
GRANT litellm_app TO maemusae;

-- CREATE DATABASE 는 IF NOT EXISTS 가 없고 트랜잭션 블록 안에서 돌 수 없어 \gexec 로 없을 때만 실행한다
SELECT 'CREATE DATABASE incident OWNER incident_owner'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'incident')\gexec
SELECT 'CREATE DATABASE security OWNER security_app'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'security')\gexec
SELECT 'CREATE DATABASE litellm OWNER litellm_app'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'litellm')\gexec

REVOKE CONNECT ON DATABASE incident FROM PUBLIC;
REVOKE CONNECT ON DATABASE security FROM PUBLIC;
REVOKE CONNECT ON DATABASE litellm FROM PUBLIC;
GRANT CONNECT ON DATABASE incident TO incident_app, incident_owner;
GRANT CONNECT ON DATABASE security TO security_app;
GRANT CONNECT ON DATABASE litellm TO litellm_app;
-- 앱이 소유자면 REVOKE 를 스스로 되돌릴 수 있다
ALTER DATABASE incident OWNER TO incident_owner;

REVOKE incident_app, incident_owner, security_app, litellm_app FROM maemusae;

-- incident_owner 는 rds_superuser 가 아니라 확장을 만들 수 없어서 마스터가 미리 만든다
\c incident
CREATE EXTENSION IF NOT EXISTS vector;
