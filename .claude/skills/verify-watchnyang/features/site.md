# 공개 주소

사용자가 `https://maemusae.watchnyang.click` 에 접속해 로그인하고 문서를 올린다.

## Sub-features

- `site-https` 화면과 API 가 HTTPS 로 응답한다.
- `site-login` 아이디와 비밀번호로 로그인한다.
- `site-upload` 프로젝트에 문서를 올리고 다시 받는다.

## How to get to it (user POV)

- 브라우저에서 `https://maemusae.watchnyang.click`
- `http://maemusae.watchnyang.click` 은 https 로 이동한다.
- `https://watchnyang.click` 은 매무새로 임시 이동(302)한다.

## Driving it with verify.sh

- **HTTPS.** `verify.sh site` 의 네 줄이 모두 `ok` 다.
- **로그인.** 사람이 브라우저에서 한다. `kubectl -n maemusae logs deploy/api --since=10m | grep /api/auth/login` 에 `"status": 200` 이 남는다.
- **업로드.** 사람이 테스트 문서를 올린다. `aws s3 ls s3://maemusae-private-<계정 ID>/mms/ --recursive` 에 객체가 생긴다.

## Gotchas

- 로그인 칸에는 이메일이 아니라 아이디를 넣는다. 없는 아이디와 틀린 비밀번호의 문구가 같다.
- 5번 연속 틀리면 5분 잠긴다.
- 회원가입은 인증 메일이 안 나가서 끝까지 되지 않는다(SES 미연결).
- AI 분석은 OpenAI 키가 없으면 503 이다.
- 업로드는 아직 한 번도 시험하지 않았다.
