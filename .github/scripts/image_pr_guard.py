"""이미지 PR App 이 연 PR 이 자기 앱의 이미지 줄과 설정 파일만 바꿨는지 검사한다.

사용: image_pr_guard.py <base sha> <head sha> <head 브랜치>
위반이 있으면 한 줄씩 출력하고 1 로 끝난다.
"""

import re
import subprocess
import sys

REGISTRY = "646170419715.dkr.ecr.ap-northeast-2.amazonaws.com"
IMAGES = "gitops/apps/images.yaml"

OWNERS = {
    "maemusae": {
        "apps": {"api", "web"},
        "config": "gitops/maemusae/app-config.yaml",
        "infra_config": "gitops/maemusae/templates/config.yaml",
    },
}

CONFIG_LINE = re.compile(r'^([A-Z][A-Z0-9_]*): "([^"\\]*)"$')
SECRET_NAME = re.compile(r"KEY|SECRET|PASSWORD|TOKEN|CREDENTIAL|DATABASE_URL")
INFRA_KEY = re.compile(r"^  ([A-Z][A-Z0-9_]*):")


def image_lines(text: str) -> dict[str, str]:
    return {
        k: v.strip()
        for line in text.splitlines()
        if line and not line.startswith("#")
        for k, _, v in [line.partition(":")]
    }


def config_lines(text: str) -> tuple[dict[str, str], list[str]]:
    values, bad = {}, []
    for line in text.splitlines():
        if not line.strip() or line.startswith("#"):
            continue
        m = CONFIG_LINE.match(line)
        if not m:
            bad.append(line)
        else:
            values[m[1]] = m[2]
    return values, bad


def check(owner: str, changed: set[str], read) -> list[str]:
    spec = OWNERS.get(owner)
    if spec is None:
        return [f"브랜치가 image/<{'|'.join(OWNERS)}>/... 형식이 아니다"]
    allowed = {IMAGES, spec["config"]}
    errors = [f"바꿀 수 없는 파일: {p}" for p in sorted(changed - allowed)]

    if IMAGES in changed:
        before, after = image_lines(read("base", IMAGES)), image_lines(read("head", IMAGES))
        if before.keys() != after.keys():
            errors.append("images.yaml 의 앱 목록이 바뀌었다")
        for app in sorted(before.keys() & after.keys()):
            if before[app] == after[app]:
                continue
            if app not in spec["apps"]:
                errors.append(f"다른 앱의 이미지 줄: {app}")
            elif not re.fullmatch(rf"{re.escape(REGISTRY)}/{app}@sha256:[0-9a-f]{{64}}", after[app]):
                errors.append(f"{app} 값이 {REGISTRY}/{app}@sha256:<64자> 가 아니다")
        if [l for l in read("base", IMAGES).splitlines() if not l or l.startswith("#")] != [
            l for l in read("head", IMAGES).splitlines() if not l or l.startswith("#")
        ]:
            errors.append("images.yaml 의 주석이나 빈 줄이 바뀌었다")

    if spec["config"] in changed:
        values, bad = config_lines(read("head", spec["config"]))
        errors += [f'설정 줄 형식은 KEY: "값": {line}' for line in bad]
        infra = {m[1] for line in read("head", spec["infra_config"]).splitlines() if (m := INFRA_KEY.match(line))}
        for key in sorted(values):
            if SECRET_NAME.search(key):
                errors.append(f"비밀로 보이는 키는 Secrets Manager 로: {key}")
            if key in infra:
                errors.append(f"인프라 설정과 겹치는 키: {key}")
    return errors


def main() -> int:
    base, head, branch = sys.argv[1:4]
    git = lambda *a: subprocess.run(["git", *a], check=True, capture_output=True, text=True).stdout

    def read(side: str, path: str) -> str:
        try:
            return git("show", f"{base if side == 'base' else head}:{path}")
        except subprocess.CalledProcessError:
            return ""

    base = git("merge-base", base, head).strip()
    m = re.fullmatch(r"image/([a-z0-9-]+)/[0-9a-f]{7,40}", branch)
    changed = set(git("diff", "--name-only", base, head).split())
    errors = check(m[1] if m else "", changed, read)
    for e in errors:
        print(e)
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
