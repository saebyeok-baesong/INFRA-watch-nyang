# 인프라 문서

INFRA-watch-nyang 의 문서 목록입니다. 무엇을 하려는지에 따라 아래 문서를 엽니다.

## 지금 상태와 계획

| 문서 | 여는 때 |
| --- | --- |
| [개발 현황](status.md) | 무엇이 적용됐고 무엇이 떠 있는지 볼 때 |
| [앞으로 할 일](roadmap.md) | 다음에 할 일과 막힌 곳을 볼 때 |
| [결정 기록](decisions.md) | 왜 이렇게 정했는지, 언제 다시 볼지 찾을 때 |

## 구조

| 문서 | 여는 때 |
| --- | --- |
| [아키텍처와 Terraform 대응](architecture.md) | 자원이 어느 층과 파일에 있는지, 층 사이 계약, 설계 이유를 볼 때 |

## 작업 절차

| 문서 | 여는 때 |
| --- | --- |
| [레포 README](../README.md) | 처음 적용, GitHub 설정, 코어타임 올리고 내리기, 접속, 로컬 검사 |
| [클러스터를 처음 올릴 때](first-cluster-up.md) | 새 OPS 를 넣고 클러스터를 처음 올려 확인할 때 |
| [런북: 매무새 DB 마이그레이션 실패](runbooks/migration-failure.md) | migrate Job 이 실패했을 때 |
| [런북: RDS 를 다른 AZ 로 옮기기](runbooks/rds-az-move.md) | 이미 있는 RDS 의 AZ 를 바꿀 때 |

## 문서를 고칠 때

- 결정을 담은 PR 은 [결정 기록](decisions.md)도 함께 고칩니다.
- 할 일을 끝낸 PR 은 [앞으로 할 일](roadmap.md)에서 그 항목을 지웁니다.
- [개발 현황](status.md)은 날짜가 붙은 기록입니다. 그 문서 끝의 명령으로 다시 만들고 날짜를 바꿉니다.
