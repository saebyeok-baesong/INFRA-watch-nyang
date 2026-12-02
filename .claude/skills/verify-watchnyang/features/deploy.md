# 새 이미지 배포

SERVICE `main` 에 병합해도 배포되지 않는다. `gitops/apps/images.yaml` 의 digest 를 바꾸는 PR 을 병합해야 Argo CD 가 배포한다.

## Sub-features

- `deploy-image` api, web 을 새 digest 로 바꾼다.
- `deploy-rollback` 이전 digest 로 되돌린다.

## How to get to it (user POV)

- SERVICE CI 의 `image` 실행이 끝나면 ECR 에 커밋 SHA 태그가 생긴다.
- `images.yaml` 의 `api`, `web` 줄을 그 digest 로 바꾼 PR 을 만든다.

## Driving it with verify.sh

- **digest 찾기.** `aws ecr describe-images --repository-name api --image-ids imageTag=<커밋 SHA> --query 'imageDetails[0].imageDigest' --output text`
- **병합 뒤.** `kubectl -n maemusae get pods,job` 에서 `migrate` 가 Complete, api 와 web 이 1/1 이다.
- **증거.** `verify.sh evidence`

## Gotchas

- migrate 가 실패하면 api 와 web 은 바뀌지 않는다. `kubectl -n maemusae logs job/migrate` 를 본다. 로그에 DB 주소가 찍힐 수 있으니 공유하기 전에 가린다.
- 롤백해도 DB 구조는 돌아가지 않는다.
- ConfigMap 이나 Secret 만 바꾸면 Pod 가 다시 뜨지 않는다. `kubectl -n maemusae rollout restart deploy/api`
