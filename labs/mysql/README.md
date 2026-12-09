# MySQL 실험 환경

MySQL 8.4, 격리 수준은 기본값(REPEATABLE READ).

## 띄우기

```bash
cd labs/mysql
docker compose up -d
```

처음 상태로 되돌리기 (테이블과 데이터가 초기화된다):

```bash
docker compose down && docker compose up -d
```

## 세션 두 개 열기

터미널을 두 개 열고 각각 실행한다.

```bash
docker exec -it techbook-mysql mysql -uroot -proot lab
```

실험 전에 환경을 기록한다.

```sql
SELECT VERSION(), @@transaction_isolation;
```

## 락 확인 (세 번째 터미널에서)

```sql
SELECT engine_transaction_id AS trx, object_name, index_name,
       lock_type, lock_mode, lock_status, lock_data
FROM performance_schema.data_locks;
```

## 실험 기록 형식

1. 무엇을 확인하나
2. **예측 (실행 전에 적기)**
3. 실행한 SQL (세션별, 순서대로)
4. 결과 (`data_locks` 포함)
5. 예측과 같았나? 다르다면 왜?
