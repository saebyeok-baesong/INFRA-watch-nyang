from image_pr_guard import IMAGES, check

R = "646170419715.dkr.ecr.ap-northeast-2.amazonaws.com"
CONFIG = "gitops/maemusae/app-config.yaml"
INFRA = "gitops/maemusae/templates/config.yaml"
HEAD = "# 주석\n\nweb: {r}/web@sha256:{w}\n\napi: {r}/api@sha256:{a}\n"
BASE_IMAGES = HEAD.format(r=R, w="1" * 64, a="2" * 64)
INFRA_TEXT = "data:\n  APP_ENV: dev\n  LLM_BASE_URL: http://x\n"


def run(files, owner="maemusae"):
    base = {IMAGES: BASE_IMAGES, INFRA: INFRA_TEXT}
    head = {**base, **files}
    changed = {p for p in head if head[p] != base.get(p)}
    return check(owner, changed, lambda side, p: (base if side == "base" else head).get(p, ""))


def test_own_image_lines_pass():
    assert run({IMAGES: HEAD.format(r=R, w="a" * 64, a="b" * 64)}) == []


def test_config_file_passes():
    assert run({CONFIG: '# 앱 설정\nFEATURE_X: "on"\n'}) == []


def test_other_file_rejected():
    assert run({"gitops/apps/root.yaml": "x"}) == ["바꿀 수 없는 파일: gitops/apps/root.yaml"]


def test_unknown_owner_rejected():
    assert run({IMAGES: HEAD.format(r=R, w="a" * 64, a="2" * 64)}, owner="")[0].startswith("브랜치가")


def test_other_registry_rejected():
    bad = HEAD.format(r=R, w="1" * 64, a="2" * 64).replace(f"{R}/api", "evil.io/api")
    assert run({IMAGES: bad}) == [f"api 값이 {R}/api@sha256:<64자> 가 아니다"]


def test_tag_instead_of_digest_rejected():
    bad = BASE_IMAGES.replace(f"web@sha256:{'1' * 64}", "web:latest")
    assert run({IMAGES: bad}) == [f"web 값이 {R}/web@sha256:<64자> 가 아니다"]


def test_new_app_line_rejected():
    assert "images.yaml 의 앱 목록이 바뀌었다" in run({IMAGES: BASE_IMAGES + f"\nops: {R}/ops@sha256:{'3' * 64}\n"})


def test_removed_blank_line_rejected():
    assert run({IMAGES: BASE_IMAGES.replace("\n\napi", "\napi")}) == ["images.yaml 의 주석이나 빈 줄이 바뀌었다"]


def test_secret_like_key_rejected():
    assert run({CONFIG: 'OPENAI_API_KEY: "sk-x"\n'}) == ["비밀로 보이는 키는 Secrets Manager 로: OPENAI_API_KEY"]


def test_infra_key_override_rejected():
    assert run({CONFIG: 'LLM_BASE_URL: "http://evil"\n'}) == ["인프라 설정과 겹치는 키: LLM_BASE_URL"]


def test_unquoted_or_nested_value_rejected():
    errs = run({CONFIG: "FEATURE_X: on\nNESTED:\n  a: b\n"})
    assert len(errs) == 3 and all(e.startswith("설정 줄 형식") for e in errs)
