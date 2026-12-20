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


AUTO = "AWS 가 자동으로 처리하고 있습니다. 10분 안에 끝났다는 알림이 없으면 RDS 콘솔을 확인하세요"
GROW = "RDS 저장 공간을 늘리세요"
# (등급, 제목, 영향, 할 일). 영향과 할 일이 None 이면 문제가 끝났다는 알림이다
RDS_EVENTS = {
    "RDS-EVENT-0004": ("[긴급]", "DB 가 꺼졌습니다", "이 DB 를 쓰는 서비스가 멈춥니다", "RDS 콘솔에서 상태를 확인하세요"),
    "RDS-EVENT-0006": ("[주의]", "켜져 있던 DB 가 스스로 다시 시작했습니다", "재시작하는 동안 서비스가 잠깐 끊겼을 수 있습니다", "매무새 접속을 확인하고, RDS 로그에서 재시작 이유를 찾으세요"),
    "RDS-EVENT-0007": ("[긴급]", "저장 공간이 다 찼습니다", "DB 에 저장할 수 없어 서비스가 멈춥니다", GROW),
    "RDS-EVENT-0013": ("[주의]", "예비 DB 로 바꾸기 시작했습니다", "바꾸는 동안 DB 연결이 끊깁니다", AUTO),
    "RDS-EVENT-0020": ("[긴급]", "DB 가 멈춰 복구를 시작했습니다", "복구가 끝날 때까지 이 DB 를 쓰는 서비스가 멈춥니다", AUTO),
    "RDS-EVENT-0021": ("[해결]", "DB 복구가 끝났습니다", None, None),
    "RDS-EVENT-0026": ("[주의]", "DB 점검(패치)을 시작했습니다", "점검하는 동안 이 DB 를 쓰는 서비스가 멈춥니다", AUTO),
    "RDS-EVENT-0027": ("[해결]", "DB 점검(패치)이 끝났습니다", None, None),
    "RDS-EVENT-0031": ("[긴급]", "DB 가 고장 상태입니다", "이 DB 를 쓰는 서비스가 멈춥니다", "RDS 콘솔에서 상태를 확인하고, 되살아나지 않으면 백업 시점으로 복원하세요"),
    "RDS-EVENT-0049": ("[해결]", "예비 DB 로 바꾸기가 끝났습니다", None, None),
    "RDS-EVENT-0089": ("[긴급]", "저장 공간이 거의 찼습니다", "가득 차면 DB 가 멈춥니다", GROW),
    "RDS-EVENT-0221": ("[긴급]", "저장 공간이 차서 DB 가 꺼졌습니다", "이 DB 를 쓰는 서비스가 멈춥니다", GROW),
    "RDS-EVENT-0222": ("[긴급]", "저장 공간이 거의 찼습니다", "가득 차면 DB 가 멈춥니다", GROW),
}
EMOJI = {"[긴급]": "🔴", "[주의]": "🟡", "[해결]": "✅"}
DONE = "문제가 끝났습니다. 할 일은 없습니다."


def render(level, title, body, name):
    """Alertmanager 템플릿(gitops/apps/kube-prometheus-stack.yaml)과 같은 모양으로 만든다."""
    return "\n".join(x for x in (f"{EMOJI[level]} **{level} {title}**", *body, f"-# 경보 이름: {name}") if x)


def rds_event(m):
    # SNS 로 오는 Event ID 는 ...USER_Events.html#RDS-EVENT-0088 같은 문서 링크다
    event_id = m["Event ID"].rsplit("#", 1)[-1]
    if event_id in SKIP_EVENT_IDS:
        return None
    if event_id in BOOT_EVENT_IDS and booting(m["Source ID"]):
        return None
    db = f"DB {m['Source ID']}"
    link = f"[RDS 콘솔 열기](<{m['Identifier Link']}>)"
    if event_id not in RDS_EVENTS:
        body = [f"**내용** {m['Event Message']}", "**할 일** 인프라 담당에게 이 알림을 전달하세요", link]
        return render("[주의]", f"{db}: 확인이 필요합니다", body, event_id)
    level, title, impact, todo = RDS_EVENTS[event_id]
    body = [f"**영향** {impact}", f"**할 일** {todo}", link] if todo else [DONE]
    return render(level, f"{db}: {title}", body, event_id)


FORMATS = {
    "FreeStorageSpace": lambda v: f"{v / 1024 ** 3:.1f}GiB",
    "CPUUtilization": lambda v: f"{v:.1f}%",
    "DatabaseConnections": lambda v: f"{v:.0f}개",
}


def current(m):
    """NewStateReason 의 '[1.8E10 (13/12/26 16:57:00)]' 에서 값과 KST 시각을 꺼낸다. 뜻을 아는 지표가 아니면 None."""
    hit = re.search(r"\[([-+0-9.Ee]+) \((\d\d)/(\d\d)/(\d\d) (\d\d:\d\d):\d\d\)", m.get("NewStateReason", ""))
    metric = (m.get("Trigger") or {}).get("MetricName", "")
    if not hit or metric not in FORMATS:
        return None
    v, d, mo, y, hm = hit.groups()
    at = datetime.strptime(f"20{y}-{mo}-{d} {hm}", "%Y-%m-%d %H:%M").replace(tzinfo=timezone.utc).astimezone(KST)
    return f"- 지금 값 {FORMATS[metric](float(v))} ({at:%m-%d %H:%M})"


def alarm(m):
    new, old = m["NewStateValue"], m.get("OldStateValue")
    # 데이터 없음: DB 나 클러스터가 꺼져 있다. OK 는 진짜 경보(ALARM)에서 풀렸을 때만 알린다
    if new == "INSUFFICIENT_DATA" or (new == "OK" and old != "ALARM"):
        return None
    # 설명은 Terraform 의 alarm_description 이다. 첫 줄이 "[등급] 제목", 나머지가 영향과 할 일이다
    head, *guide = (m.get("AlarmDescription") or f"[주의] {m['AlarmName']}").strip().splitlines()
    level, _, title = head.partition(" ")
    if level not in EMOJI:
        level, title = "[주의]", head
    if new == "OK":
        return render("[해결]", title, [DONE, current(m)], m["AlarmName"])
    guide = guide or [f"**내용** {m.get('NewStateReason', '')}"]
    return render(level, title, [*guide, current(m)], m["AlarmName"])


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
