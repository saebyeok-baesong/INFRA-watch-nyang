import os
import pathlib
import sys
import types
from datetime import datetime, timezone

sys.dont_write_bytecode = True
sys.modules["boto3"] = types.SimpleNamespace(client=lambda name: None)
sys.path.insert(0, str(pathlib.Path(__file__).parent))
import main  # noqa: E402

os.environ.update({
    "URLS": '["https://example.test/", "https://example.test/api/auth/terms"]',
    "WINDOW_START": "14:10",
    "WINDOW_END": "17:25",
    "METRIC_NAMESPACE": "WatchNyang/Probe",
    "SITE": "example.test",
})


class FakeCloudWatch:
    def __init__(self):
        self.sent = []

    def put_metric_data(self, **kwargs):
        self.sent.append(kwargs)


def utc(text):
    return datetime.fromisoformat(text).replace(tzinfo=timezone.utc)


# 2026-12-08 은 화요일. 05:10 UTC = 14:10 KST
assert main.in_window(utc("2026-12-08T05:10"), "14:10", "17:25")
assert not main.in_window(utc("2026-12-08T05:09"), "14:10", "17:25")
assert not main.in_window(utc("2026-12-08T08:25"), "14:10", "17:25")
assert not main.in_window(utc("2026-12-12T05:00"), "14:10", "17:25"), "토요일은 보지 않는다"

# 코어타임 밖에는 지표를 남기지 않는다
cw = FakeCloudWatch()
assert main.handler({}, None, now=utc("2026-12-08T10:00"), cloudwatch=cw) == {"skipped": True}
assert cw.sent == []

# 모두 열리면 1
cw = FakeCloudWatch()
out = main.handler({}, None, now=utc("2026-12-08T06:00"), cloudwatch=cw, checker=lambda url: (True, 200))
assert out["healthy"] and cw.sent[0]["MetricData"][0]["Value"] == 1
assert cw.sent[0]["MetricData"][0]["Dimensions"] == [{"Name": "Site", "Value": "example.test"}]

# 하나라도 안 열리면 0
cw = FakeCloudWatch()
out = main.handler({}, None, now=utc("2026-12-08T06:00"), cloudwatch=cw,
                   checker=lambda url: (not url.endswith("terms"), 503 if url.endswith("terms") else 200))
assert not out["healthy"] and cw.sent[0]["MetricData"][0]["Value"] == 0

# 순간 끊김은 다시 열어 보고 넘긴다. 끝까지 안 되면 마지막 상태 코드
codes = iter([0, 200])
assert main.check("u", get=lambda url: next(codes), sleep=lambda s: None) == (True, 200)
codes = iter([502, 0, 503])
assert main.check("u", get=lambda url: next(codes), sleep=lambda s: None) == (False, 503)

print("ok")
