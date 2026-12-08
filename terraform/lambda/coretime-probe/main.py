"""코어타임에 서비스가 밖에서 열리는지 본다.

와치냥은 클러스터 안에서 돌아서 클러스터가 통째로 멈추면 그 사실을 알릴 수 없다. 이 함수는 클러스터 밖에서
5분마다 주소를 열어 보고 결과를 CloudWatch 지표(1 정상, 0 실패)로 남긴다. 경보는 지표에 건 CloudWatch 경보가
상태가 바뀔 때만 alerts 주제로 보내므로, 장애가 이어져도 Discord 에 같은 알림이 쌓이지 않는다.

클러스터가 꺼진 시간(코어타임 밖)에는 아무것도 하지 않는다. 지표가 비면 경보는 정상으로 본다.
"""
import json
import logging
import os
import time
import urllib.error
import urllib.request
from datetime import datetime, timedelta, timezone

import boto3

log = logging.getLogger()
log.setLevel(logging.INFO)

KST = timezone(timedelta(hours=9))
ATTEMPTS = 3
RETRY_SECONDS = 10
TIMEOUT_SECONDS = 10


def in_window(now, start, end):
    """평일 start 이상 end 미만(KST, HH:MM)."""
    local = now.astimezone(KST)
    hm = local.strftime("%H:%M")
    return local.isoweekday() <= 5 and start <= hm < end


def status_of(url):
    """HTTP 상태 코드. 연결이 안 되면 0."""
    req = urllib.request.Request(url, headers={"User-Agent": "watchnyang-coretime-probe"})
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT_SECONDS) as resp:
            return resp.status
    except urllib.error.HTTPError as e:
        return e.code
    except (urllib.error.URLError, TimeoutError, OSError):
        return 0


def check(url, attempts=ATTEMPTS, wait=RETRY_SECONDS, get=status_of, sleep=time.sleep):
    """2xx, 3xx 면 정상. 순간 끊김은 넘기려고 몇 번 다시 열어 본다."""
    code = 0
    for i in range(attempts):
        code = get(url)
        if 200 <= code < 400:
            return True, code
        if i < attempts - 1:
            sleep(wait)
    return False, code


def handler(event, context, now=None, cloudwatch=None, checker=check):
    now = now or datetime.now(timezone.utc)
    if not in_window(now, os.environ["WINDOW_START"], os.environ["WINDOW_END"]):
        return {"skipped": True}
    results = {url: checker(url) for url in json.loads(os.environ["URLS"])}
    healthy = all(ok for ok, _ in results.values())
    for url, (ok, code) in results.items():
        (log.info if ok else log.warning)("%s %s %s", "ok" if ok else "FAIL", code, url)
    (cloudwatch or boto3.client("cloudwatch")).put_metric_data(
        Namespace=os.environ["METRIC_NAMESPACE"],
        MetricData=[{
            "MetricName": "Healthy",
            "Dimensions": [{"Name": "Site", "Value": os.environ["SITE"]}],
            "Value": 1 if healthy else 0,
            "Unit": "Count",
        }],
    )
    return {"healthy": healthy, "results": {u: c for u, (_, c) in results.items()}}
