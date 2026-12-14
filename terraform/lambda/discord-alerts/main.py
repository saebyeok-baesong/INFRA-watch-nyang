import json
import os
import re
import urllib.request
from datetime import datetime, timedelta, timezone

import boto3

# Discord 에는 사람이 손을 대야 하는 알림만 보낸다. 버린 알림도 같은 alerts 주제의 메일에는 모두 남는다.
#
# 버리는 RDS 이벤트. eks.sh 가 평일마다 RDS 를 끄고 켤 때와 RDS 가 혼자 켜졌다가 sweep 이 다시 끌 때 나는 것이다
#  0087 정지, 0088 시작, 0154 7일 정지 한도를 넘겨 스스로 시작(30분 안에 sweep 이 다시 끈다)
SKIP_EVENT_IDS = frozenset({"RDS-EVENT-0087", "RDS-EVENT-0088", "RDS-EVENT-0154"})
# 켤 때마다 따라 나오는 재시작, 복구 이벤트. 꺼 둔 DB 를 켜는 중이면 버리고, 켜져 있던 DB 가 스스로 재시작했으면(엔진 장애) 알린다
#  0006 재시작, 0020 복구 시작, 0021 복구 완료
BOOT_EVENT_IDS = frozenset({"RDS-EVENT-0006", "RDS-EVENT-0020", "RDS-EVENT-0021"})
# 켜지는 중에는 마지막 전원 기록이 아직 stopped 다. started 는 재시작 2~70초 뒤에 남는다. 알림이 늦게 올 때를 위해 잠깐 더 본다
BOOT_GRACE = timedelta(minutes=5)
# 정지는 최대 7일이라 14일이면 마지막 정지 기록이 들어 있다. RDS 가 이벤트를 보관하는 기간도 14일이다
POWER_LOG_MINUTES = 14 * 24 * 60

KST = timezone(timedelta(hours=9))

_webhook_url = None


def webhook_url():
    global _webhook_url
    if _webhook_url is None:
        secret = boto3.client("secretsmanager").get_secret_value(SecretId=os.environ["WEBHOOK_SECRET_ID"])
        _webhook_url = secret["SecretString"].strip()
    return _webhook_url


def booting(db_id):
    """꺼 둔 DB 를 켜는 중이거나 방금 켰으면 True. 확인하지 못하면 False 를 돌려 알림을 보낸다."""
    try:
        events = boto3.client("rds").describe_events(
            SourceType="db-instance", SourceIdentifier=db_id, EventCategories=["notification"], Duration=POWER_LOG_MINUTES
        )["Events"]
    except Exception as e:  # noqa: BLE001 권한, 네트워크 오류여도 알림은 보낸다
        print(f"describe_events {db_id}: {e}")
        return False
    power = [e for e in events if e["Message"] in ("DB instance stopped", "DB instance started")]
    if not power:
        return False
    last = max(power, key=lambda e: e["Date"])
    return last["Message"] == "DB instance stopped" or datetime.now(timezone.utc) - last["Date"] < BOOT_GRACE


def rds_event(m):
    # SNS 로 오는 Event ID 는 ...USER_Events.html#RDS-EVENT-0088 같은 문서 링크다
    event_id = m["Event ID"].rsplit("#", 1)[-1]
    if event_id in SKIP_EVENT_IDS:
        return None
    if event_id in BOOT_EVENT_IDS and booting(m["Source ID"]):
        return None
    return f"🚨 **RDS {m['Source ID']}** {event_id}\n{m['Event Message']}\n{m['Identifier Link']}"


def fmt_value(metric, v):
    if metric == "FreeStorageSpace":
        return f"{v / 1024 ** 3:.1f}GiB"
    if metric == "CPUUtilization":
        return f"{v:.1f}%"
    if metric == "DatabaseConnections":
        return f"{v:.0f}개"
    return f"{v:g}"


def current(m):
    """NewStateReason 의 '[1.8E10 (13/12/26 16:57:00)]' 에서 값과 KST 시각을 꺼낸다. 못 꺼내면 None."""
    hit = re.search(r"\[([-+0-9.Ee]+) \((\d\d)/(\d\d)/(\d\d) (\d\d:\d\d):\d\d\)", m.get("NewStateReason", ""))
    if not hit:
        return None
    v, d, mo, y, hm = hit.groups()
    at = datetime.strptime(f"20{y}-{mo}-{d} {hm}", "%Y-%m-%d %H:%M").replace(tzinfo=timezone.utc).astimezone(KST)
    metric = (m.get("Trigger") or {}).get("MetricName", "")
    return f"지금 값 {fmt_value(metric, float(v))} ({at:%m-%d %H:%M} KST)"


def alarm(m):
    new, old = m["NewStateValue"], m.get("OldStateValue")
    # 데이터 없음: DB 나 클러스터가 꺼져 있다. OK 는 진짜 경보(ALARM)에서 풀렸을 때만 알린다
    if new == "INSUFFICIENT_DATA" or (new == "OK" and old != "ALARM"):
        return None
    title = m.get("AlarmDescription") or m["AlarmName"]
    head = f"🚨 **경보** {title}" if new == "ALARM" else f"✅ **회복** {title} 상태가 끝났다"
    now = current(m)
    lines = [head, now or m.get("NewStateReason", "")]
    if m.get("AlarmDescription"):
        lines.append(f"경보 이름: {m['AlarmName']}")
    return "\n".join(x for x in lines if x)


SHAPES = (("Event ID", rds_event), ("AlarmName", alarm))


def format_message(raw):
    try:
        m = json.loads(raw)
    except ValueError:
        return raw
    if isinstance(m, dict):
        for key, fmt in SHAPES:
            if key in m:
                return fmt(m)
    return raw


def post(content):
    req = urllib.request.Request(
        webhook_url(),
        data=json.dumps({"content": content[:2000]}).encode(),
        # Discord 는 urllib 기본 User-Agent 를 403 으로 막는다
        headers={"Content-Type": "application/json", "User-Agent": "maemusae-discord-alerts"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=10) as resp:
        resp.read()


def handler(event, context):
    for record in event["Records"]:
        content = format_message(record["Sns"]["Message"])
        if content:
            post(content)
