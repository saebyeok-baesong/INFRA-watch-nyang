-- ops 인스턴스에 마스터 사용자(maemusae)로 실행한다. 실행 방법은 docs/architecture.md "와치냥 Web 시연 DB 만들기"
-- 다시 실행해도 같은 상태가 되고, 비밀번호는 WEB_DB_PASSWORD 값으로 바뀐다
\set ON_ERROR_STOP on
\getenv web_password WEB_DB_PASSWORD
SELECT length(:'web_password') >= 32 AS password_ok \gset
\if :password_ok
\else
  DO $$ BEGIN RAISE EXCEPTION 'WEB_DB_PASSWORD must be at least 32 characters'; END $$;
\endif

SELECT 'CREATE ROLE web_demo_owner LOGIN'
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'web_demo_owner')\gexec
-- 웹의 SQLAlchemy 풀이 최대 15개를 연다. 나머지는 마이그레이션과 이관이 쓴다
ALTER ROLE web_demo_owner PASSWORD :'web_password' CONNECTION LIMIT 18;

SELECT 'CREATE DATABASE watchnyang_web_demo'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'watchnyang_web_demo')\gexec

BEGIN;
GRANT web_demo_owner TO maemusae;
ALTER DATABASE watchnyang_web_demo OWNER TO web_demo_owner;
REVOKE CONNECT, TEMPORARY ON DATABASE watchnyang_web_demo FROM PUBLIC;
REVOKE web_demo_owner FROM maemusae;
COMMIT;
