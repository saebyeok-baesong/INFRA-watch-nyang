"""가상 키를 Secrets Manager 값 그대로 LiteLLM 에 등록한다. 있으면 설정만 맞춘다. 다시 실행해도 같은 상태가 된다."""
import json
import os
import sys
import urllib.error
import urllib.request

BASE = os.environ.get("LITELLM_URL", "http://localhost:4000")
HEADERS = {"Authorization": f"Bearer {os.environ['LITELLM_MASTER_KEY']}", "Content-Type": "application/json"}


def call(method: str, path: str, body: dict | None = None) -> tuple[int, dict]:
    req = urllib.request.Request(BASE + path, method=method, headers=HEADERS, data=json.dumps(body).encode() if body else None)
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        return e.code, {"error": e.read().decode(errors="replace")[:300]}


def main() -> int:
    specs = json.loads(os.environ["KEY_SPECS"])
    for spec in specs:
        key = os.environ[spec.pop("key_env")]
        body = {"key": key, **spec}
        status, _ = call("GET", f"/key/info?key={key}")
        status, resp = call("POST", "/key/update" if status == 200 else "/key/generate", body)
        print(json.dumps({"key_alias": spec["key_alias"], "status": status, **({"error": resp["error"]} if "error" in resp else {})}))
        if status != 200:
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
