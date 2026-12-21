# 런북: 이미 있는 RDS 를 다른 AZ 로 옮기기

`databases[*].availability_zone` 을 바꾸면 Terraform 은 인스턴스를 지우고 새로 만들려고 한다(`availability_zone` 은 바꾸면 새로 만드는 속성이다). 삭제 방지(`rds_deletion_protection = true`)가 켜져 있어 apply 는 그 자리에서 실패하고 데이터는 남지만, 옮기지는 못한다. 그래서 AWS 쪽에서 먼저 옮기고, 옮긴 뒤의 AZ 를 Terraform 에 적는다. 그러면 plan 에 AZ 변경이 나오지 않는다.

옮기는 방법은 Multi-AZ 를 잠깐 켜서 대기 인스턴스를 목표 AZ 에 만들고, 장애 조치로 그쪽을 주 인스턴스로 바꾼 뒤 Multi-AZ 를 다시 끄는 것이다. 엔드포인트 주소와 데이터, 비밀번호가 그대로라 앱 설정을 바꿀 일이 없다.

2026-12-14 새벽에 이 순서로 `maemusae-ops` 를 2a 에서 2c 로 옮겼다. 스냅숏 3분, Multi-AZ 켜기 12분(대기 AZ 가 표시될 때까지), 장애 조치 30초, 끄기 5분이 걸렸다.

## 먼저 알아 둘 것

- **장애 조치 때 1~2분 접속이 끊긴다.** 쓰는 앱이 없는 시간(클러스터를 내린 뒤나 올리기 전)에 한다.
- **옮기는 동안 Terraform PR 을 merge 하지 않는다.** apply 가 Multi-AZ 를 다시 끄려 하고, AZ 가 바뀐 뒤에는 인스턴스를 새로 만들려다 삭제 방지에 막혀 실패한다. 5단계를 merge 할 때까지 기다린다.
- **비용은 몇 시간 치 Multi-AZ 요금이다.** db.t4g.micro Multi-AZ 는 서울에서 시간당 약 $0.051 이다. 전환에 30분에서 1시간이 걸린다.
- **DB 서브넷 그룹에 목표 AZ 서브넷이 있어야 한다.** 지금 그룹은 2a, 2c 라 대기 인스턴스는 2c 에 생긴다.
- **정지된 RDS 는 바꿀 수 없다.** 먼저 켠다.
- **정리 작업이 중간에 DB 를 끌 수 있다.** 코어타임 밖에서는 `eks.yml` 의 sweep 이 켜진 RDS 를 끈다. 단계 사이에 `stopped` 가 보이면 다시 켜고 같은 단계부터 이어 간다. 데이터와 전환 상태는 남는다.
- 아래 명령의 `DB` 와 목표 AZ 만 바꾸면 service 도 같은 순서로 옮길 수 있다.

## 1. 켜고 스냅숏 (10분)

```bash
export AWS_REGION=ap-northeast-2 DB=watchnyang-ops TARGET_AZ=ap-northeast-2c

aws rds start-db-instance --db-instance-identifier "$DB" || true   # 이미 켜져 있으면 실패해도 된다
aws rds wait db-instance-available --db-instance-identifier "$DB"

aws rds create-db-snapshot --db-instance-identifier "$DB" --db-snapshot-identifier "$DB-before-az-move"
aws rds wait db-snapshot-available --db-snapshot-identifier "$DB-before-az-move"
```

## 2. Multi-AZ 켜기 (20~40분)

```bash
aws rds modify-db-instance --db-instance-identifier "$DB" --multi-az --apply-immediately
sleep 60
aws rds wait db-instance-available --db-instance-identifier "$DB"

# 대기 인스턴스 AZ 는 전환이 끝난 뒤에도 몇 분 동안 None 으로 나온다. 값이 나올 때까지 다시 조회한다
aws rds describe-db-instances --db-instance-identifier "$DB" \
  --query 'DBInstances[0].[AvailabilityZone,SecondaryAvailabilityZone,MultiAZ]' --output text
# 기대: ap-northeast-2a  ap-northeast-2c  True
```

대기 인스턴스 AZ(두 번째 값)가 다른 AZ 로 나오면 멈추고 4단계로 Multi-AZ 를 끈다.

## 3. 장애 조치로 주 인스턴스를 바꾸기 (5분)

```bash
aws rds reboot-db-instance --db-instance-identifier "$DB" --force-failover
sleep 60
aws rds wait db-instance-available --db-instance-identifier "$DB"

aws rds describe-db-instances --db-instance-identifier "$DB" \
  --query 'DBInstances[0].[AvailabilityZone,SecondaryAvailabilityZone]' --output text
# 기대: ap-northeast-2c  ap-northeast-2a
# 이 값은 10분 가까이 옛 AZ 로 나온다. 실제 위치는 엔드포인트 IP 로 바로 안다(2a 는 10.50.100.x, 2c 는 10.50.101.x)
dig +short "$(aws rds describe-db-instances --db-instance-identifier "$DB" --query 'DBInstances[0].Endpoint.Address' --output text)"
```

## 4. Multi-AZ 끄기 (10~20분)

```bash
aws rds modify-db-instance --db-instance-identifier "$DB" --no-multi-az --apply-immediately
sleep 60
aws rds wait db-instance-available --db-instance-identifier "$DB"

aws rds describe-db-instances --db-instance-identifier "$DB" \
  --query 'DBInstances[0].[AvailabilityZone,MultiAZ]' --output text
# 기대: ap-northeast-2c  False
```

## 5. Terraform 과 맞추기

`terraform/envs/dev/10-base` 에서 plan 을 보고 `module.rds["ops"]` 에 replace 가 없는지 확인한 뒤 apply 한다(main 에 merge 하면 terraform 워크플로가 Environment 승인 뒤 apply 한다).

```bash
terraform -chdir=terraform/envs/dev/10-base plan | grep -E 'module.rds\["ops"\].aws_db_instance.this (must be replaced|will be updated)' -A3
```

- `must be replaced` 가 보이면 apply 하지 않는다. AZ 가 아직 다르다는 뜻이다.
- `will be updated` 는 보안 그룹 교체(`vpc_security_group_ids`) 때문이라 괜찮다.

끝나면 `eks.sh sweep`(또는 다음 정리 스케줄)이 코어타임 밖에서 DB 를 다시 끈다. 스냅숏은 확인이 끝나면 지운다.

```bash
aws rds delete-db-snapshot --db-snapshot-identifier "$DB-before-az-move"
```

## 잘못됐을 때

- **2~4단계 어디서든 멈췄을 때:** Multi-AZ 를 끄면(4단계) 원래 상태로 돌아간다. 데이터는 그대로다.
- **데이터가 이상할 때:** 1단계 스냅숏을 `restore-db-instance-from-db-snapshot` 으로 목표 AZ 에 새 인스턴스로 복원하고, 앱 연결 정보를 새 엔드포인트로 바꾼다. 이 경우 Terraform state 도 새 인스턴스로 옮겨야 해서 인프라 리드와 함께 한다.
