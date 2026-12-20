import json
import pathlib
import sys
import types
from datetime import datetime, timedelta, timezone

sys.dont_write_bytecode = True

# RDS 에 남은 기록. (몇 분 전, 종류, 문구), 오래된 것부터. None 이면 호출이 실패한 것처럼 한다
recent = []


class FakeRds:
    def describe_events(self, **kw):
        assert kw["SourceType"] == "db-instance" and kw["SourceIdentifier"] == "maemusae-ops", kw
        if recent is None:
            raise RuntimeError("AccessDenied")
        now = datetime.now(timezone.utc)
        return {"Events": [{"Date": now - timedelta(minutes=ago), "Message": text} for ago, kind, text in recent
                           if ago <= kw["Duration"] and kind in kw.get("EventCategories", [kind])]}


sys.modules["boto3"] = types.SimpleNamespace(client=lambda name: FakeRds() if name == "rds" else None)
sys.path.insert(0, str(pathlib.Path(__file__).parent))
import main  # noqa: E402

sent = []
main.post = sent.append


def sns(message):
    return {"Records": [{"Sns": {"Message": message}}]}


def rds(event_id, text):
    return json.dumps({
        "Event Source": "db-instance",
        "Source ID": "maemusae-ops",
        "Event ID": f"http://docs.amazonwebservices.com/AmazonRDS/latest/UserGuide/USER_Events.html#{event_id}",
        "Event Message": text,
        "Identifier Link": "https://console.aws.amazon.com/rds/home?region=ap-northeast-2#dbinstance:id=maemusae-ops",
    })


def cw(name, new, old, reason, metric="", desc=None):
    m = {"AlarmName": name, "NewStateValue": new, "OldStateValue": old, "NewStateReason": reason,
         "Trigger": {"MetricName": metric}}
    if desc:
        m["AlarmDescription"] = desc
    return json.dumps(m)


# 1. 매일 끄고 켜기, 7일 한도 자동 시작은 보내지 않는다
for eid, text in [("RDS-EVENT-0087", "DB instance stopped"), ("RDS-EVENT-0088", "DB instance started"),
                  ("RDS-EVENT-0154", "DB instance is being started due to it exceeding the maximum allowed time being stopped.")]:
    main.handler(sns(rds(eid, text)), None)
assert sent == [], sent

STOPPED, STARTED = ("notification", "DB instance stopped"), ("notification", "DB instance started")
BOOT = [("RDS-EVENT-0020", "Recovery of the DB instance has started."), ("RDS-EVENT-0021", "Recovery of the DB instance is complete."),
        ("RDS-EVENT-0006", "DB instance restarted")]
DAY = 24 * 60

# 2. 꺼 둔 DB 를 켤 때의 복구, 재시작은 보내지 않는다. RDS 는 "started" 를 맨 마지막에 남긴다 (2026-12-14 14:31 에 온 묶음)
for stopped_ago in (60, 3 * DAY, 7 * DAY):
    recent = [(stopped_ago + 300, *STARTED), (stopped_ago, *STOPPED), (1, "recovery", BOOT[0][1])]
    for eid, text in BOOT:
        main.handler(sns(rds(eid, text)), None)
    assert sent == [], (stopped_ago, sent)

# 2-1. "started" 가 재시작 2초 뒤에 남은 날도 있다. 알림이 늦게 와서 "started" 가 먼저 보여도 보내지 않는다
recent = [(DAY, *STOPPED), (0.1, *STARTED)]
main.handler(sns(rds(*BOOT[2])), None)
assert sent == [], sent

# 3. 켜져 있던 DB 가 스스로 재시작하면 보낸다
recent = [(DAY, *STOPPED), (40, *STARTED), (1, "recovery", BOOT[0][1])]
for eid, text in BOOT:
    main.handler(sns(rds(eid, text)), None)
assert len(sent) == 3 and sent[-1].startswith("🟡 **[주의] DB maemusae-ops: 켜져 있던 DB 가 스스로 다시 시작했습니다**\n**영향** "), sent
assert "dbinstance:id=maemusae-ops" in sent[-1] and sent[-1].endswith("-# 경보 이름: RDS-EVENT-0006"), sent[-1]
assert sent[1] == "✅ **[해결] DB maemusae-ops: DB 복구가 끝났습니다**\n문제가 끝났습니다. 할 일은 없습니다.\n-# 경보 이름: RDS-EVENT-0021", sent[1]

# 4. 최근 이벤트를 읽지 못하면 놓치지 않게 보낸다
recent = None
main.handler(sns(rds("RDS-EVENT-0020", "Recovery of the DB instance has started.")), None)
assert "RDS-EVENT-0020" in sent[-1], sent[-1]
recent = []
main.handler(sns(rds("RDS-EVENT-0021", "Recovery of the DB instance is complete.")), None)
assert "RDS-EVENT-0021" in sent[-1], sent[-1]

# 5. 목록에 없는 RDS 이벤트(장애, 저장 공간 부족 등)는 그대로 보낸다
main.handler(sns(rds("RDS-EVENT-0031", "DB instance put into incompatible-parameters state")), None)
assert sent[-1].startswith("🔴 **[긴급] DB maemusae-ops: DB 가 고장 상태입니다**"), sent[-1]
main.handler(sns(rds("RDS-EVENT-0158", "Database instance is in a state that cannot be upgraded")), None)
assert "확인이 필요합니다" in sent[-1] and "cannot be upgraded" in sent[-1], sent[-1]

n = len(sent)
# 6. DB 를 켜서 데이터 없음 -> OK 가 된 경보 세 개는 보내지 않는다 (2026-12-14 01:57 에 온 묶음)
main.handler(sns(cw("maemusae-ops-free-storage", "OK", "INSUFFICIENT_DATA",
                    "Threshold Crossed: 1 datapoint [1.8289053696E10 (13/12/26 16:57:00)] was not less than the threshold (2.147483648E9).",
                    "FreeStorageSpace", "maemusae-ops: 남은 저장 공간 2GiB 미만")), None)
main.handler(sns(cw("maemusae-ops-connections", "OK", "INSUFFICIENT_DATA",
                    "Threshold Crossed: 1 datapoint [0.0 (13/12/26 16:57:00)] was not greater than the threshold (70.0).",
                    "DatabaseConnections", "maemusae-ops: 연결 70개 초과")), None)
# 7. DB 를 꺼서 데이터 없음이 된 것도 보내지 않는다
main.handler(sns(cw("maemusae-ops-cpu", "INSUFFICIENT_DATA", "OK", "Insufficient Data", "CPUUtilization")), None)
assert len(sent) == n, sent[n:]

# 8. 진짜 경보는 설명, 지금 값, KST 시각과 함께 보낸다
main.handler(sns(cw("maemusae-ops-cpu", "ALARM", "OK",
                    "Threshold Crossed: 3 datapoints [92.345 (14/12/26 05:10:00), 90.0 (14/12/26 05:05:00)] were greater than the threshold (80.0).",
                    "CPUUtilization", "[주의] DB maemusae-ops: CPU 사용률이 80% 를 넘었습니다\n**영향** 느려질 수 있습니다\n**할 일** 쿼리를 확인하세요\n")), None)
assert sent[-1] == ("🟡 **[주의] DB maemusae-ops: CPU 사용률이 80% 를 넘었습니다**\n**영향** 느려질 수 있습니다\n**할 일** 쿼리를 확인하세요\n"
                    "- 지금 값 92.3% (12-14 14:10)\n-# 경보 이름: maemusae-ops-cpu"), sent[-1]

main.handler(sns(cw("maemusae-ops-free-storage", "ALARM", "OK",
                    "Threshold Crossed: 3 datapoints [1.5E9 (14/12/26 05:10:00)] were less than the threshold (2.147483648E9).",
                    "FreeStorageSpace", "maemusae-ops: 남은 저장 공간 2GiB 미만")), None)
assert "지금 값 1.4GiB" in sent[-1], sent[-1]

# 9. 경보에서 풀린 OK 는 회복으로 보낸다
main.handler(sns(cw("maemusae-ops-cpu", "OK", "ALARM",
                    "Threshold Crossed: 1 datapoint [12.0 (14/12/26 05:30:00)] was not greater than the threshold (80.0).",
                    "CPUUtilization", "[주의] DB maemusae-ops: CPU 사용률이 80% 를 넘었습니다\n**영향** 느려질 수 있습니다\n**할 일** 쿼리를 확인하세요\n")), None)
assert sent[-1] == ("✅ **[해결] DB maemusae-ops: CPU 사용률이 80% 를 넘었습니다**\n문제가 끝났습니다. 할 일은 없습니다.\n"
                    "- 지금 값 12.0% (12-14 14:30)\n-# 경보 이름: maemusae-ops-cpu"), sent[-1]

# 10. 뜻을 모르는 지표(외부 점검의 0, 1)는 값을 보내지 않는다
main.handler(sns(cw("maemusae-coretime-probe", "ALARM", "OK",
                    "Threshold Crossed: 2 datapoints [0.0 (15/12/26 05:12:00), 0.0 (15/12/26 05:07:00)] were less than the threshold (1.0).",
                    "Healthy", "[긴급] 매무새: 밖에서 접속되지 않습니다\n**영향** 고객이 열지 못합니다")), None)
assert sent[-1] == "🔴 **[긴급] 매무새: 밖에서 접속되지 않습니다**\n**영향** 고객이 열지 못합니다\n-# 경보 이름: maemusae-coretime-probe", sent[-1]

# 11. 설명이 없거나 등급이 없는 경보도 보낸다
main.handler(sns(json.dumps({"AlarmName": "maemusae-x", "NewStateValue": "ALARM", "NewStateReason": "Threshold Crossed"})), None)
assert sent[-1] == "🟡 **[주의] maemusae-x**\n**내용** Threshold Crossed\n-# 경보 이름: maemusae-x", sent[-1]
main.handler(sns(cw("maemusae-y", "ALARM", "OK", "Threshold Crossed", desc="예전 설명")), None)
assert sent[-1].startswith("🟡 **[주의] 예전 설명**\n**내용** Threshold Crossed"), sent[-1]

# 12. 모양을 모르는 메시지(Budgets 등)는 그대로 보낸다
main.handler(sns("plain text"), None)
main.handler(sns('["json", "but not a known shape"]'), None)
assert sent[-2:] == ["plain text", '["json", "but not a known shape"]'], sent[-2:]

print("ok")
