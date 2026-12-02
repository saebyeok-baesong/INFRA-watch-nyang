# Argo CD

Git 과 클러스터가 같은지, 배포가 어디서 멈췄는지 본다. 인터넷에 공개하지 않는다.

## Sub-features

- `argocd-ui` 브라우저로 앱 상태를 본다.
- `argocd-cli` 터미널로 같은 상태를 본다.

## How to get to it (user POV)

- `verify.sh tunnel argocd` 를 켜 두고 `https://localhost:8443`. 인증서 경고는 자체 서명이라 나온다.
- 터미널에서 `kubectl -n argocd get applications`

로그인 아이디는 `admin` 이다. 비밀번호는 화면에 찍지 않고 클립보드로 복사한다.

```sh
aws eks update-kubeconfig --name maemusae --kubeconfig ~/.kube/maemusae
export KUBECONFIG=~/.kube/maemusae
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d | pbcopy
```

## Driving it with verify.sh

- **UI.** `verify.sh observe` 의 `argocd ui` 가 `ok` 다.
- **앱 상태.** `verify.sh doctor` 에서 `root`, `traefik` 이 `Synced/Healthy` 다.

## Gotchas

- 화면에서 Sync, Delete, Rollback 을 누르지 않는다. 바꿀 것은 PR 로 한다. `selfHeal` 이 직접 바꾼 것을 되돌린다.
- 클러스터를 새로 올리면 초기 비밀번호가 바뀐다.
- OpenAI 키가 비어 있으면 `maemusae` 가 Degraded 다.
