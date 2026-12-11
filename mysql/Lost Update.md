## Lost Update

> 자료: Hibernate Optimistic concurrency control, MySQL 8.4 Locking Reads, labs/mysql 실험
> 날짜: 2026-12-10

## 질문

- Lost Update는 언제 생기나?
- 낙관적 락(`@Version`)은 Lost Update를 어떻게 막나?
- 막은 결과로 무엇을 치르나?

## Lost Update란

나중에 저장한 쪽이, 먼저 저장된 다른 트랜잭션의 변경을 모르고 덮어써서 지워버리는 것.

1. A가 계좌를 읽는다. 잔고 100만 원
2. 그 사이에 B가 같은 계좌를 90만 원으로 바꾸고 커밋한다
3. A는 2번을 모른 채, 1번에서 읽은 100만 원을 기준으로 계산해서 저장한다
4. B가 저장한 90만 원이 사라진다

## 공식 문서가 말하는 것

- Hibernate는 버전 번호나 타임스탬프로 충돌하는 갱신을 감지하고 Lost Update를 막는다. ([Hibernate: Optimistic concurrency control](https://docs.hibernate.org/stable/core.old/reference/en/html/transactions-optimistic.html))
- 버전 검사를 하지 않으면 마지막에 커밋한 쪽이 이기는 방식이 기본이 된다. (같은 문서)
- 엔티티가 바뀌었으면 Hibernate는 flush할 때 version을 자동으로 올린다. (같은 문서)
- 일반 SELECT는 스냅샷을 읽고, UPDATE와 `FOR UPDATE`는 최신 커밋 데이터를 읽는다. ([MySQL 8.4: Locking Reads](https://dev.mysql.com/doc/refman/8.4/en/innodb-locking-reads.html))

## 직접 실험한 것

### 실험 1: version 조건이 Lost Update를 막는지

계좌 하나를 두 트랜잭션이 동시에 바꾼다. 처음 상태는 balance 1,000,000, reserved 100,000, version 5다.

```sql
CREATE TABLE opt_accounts (
    id       BIGINT PRIMARY KEY,
    balance  BIGINT NOT NULL,
    reserved BIGINT NOT NULL,
    version  BIGINT NOT NULL
);
INSERT INTO opt_accounts VALUES (1, 1000000, 100000, 5);
```

| 순서 | 세션 | SQL | 의미 |
|---|---|---|---|
| 1 | A | `BEGIN;` `SELECT * FROM opt_accounts WHERE id = 1;` | 계좌 읽기 (일반 SELECT) |
| 2 | B | `BEGIN;` `SELECT * FROM opt_accounts WHERE id = 1 FOR UPDATE;` | 계좌 잠금 |
| 3 | B | `UPDATE opt_accounts SET balance = 900000, reserved = 0, version = 6 WHERE id = 1 AND version = 5;` `COMMIT;` | 묶어둔 100,000원을 풀고 balance에서 100,000원을 빼고 커밋 |
| 4 | A | `SELECT * FROM opt_accounts WHERE id = 1;` | 다시 읽기 |
| 5 | A | `UPDATE opt_accounts SET balance = 1000000, reserved = 150000, version = 6 WHERE id = 1 AND version = 5;` | 1번에서 읽은 값에 50,000원을 더 묶어서 저장 |

결과:

```
2번  SELECT ... FOR UPDATE   기다리지 않고 바로 1행 (balance 1000000, version 5)
3번  UPDATE                  Rows matched: 1  Changed: 1
4번  SELECT                  version 5
5번  UPDATE                  Rows matched: 0  Changed: 0
```

관찰:

- 2번에서 B가 기다리지 않았다. A의 일반 SELECT는 락을 잡지 않기 때문이다.
- 4번에서 A에게는 B가 커밋한 version 6이 보이지 않았다. 스냅샷이 1번의 첫 SELECT 시점에 만들어졌기 때문이다.
- 5번의 UPDATE는 최신 커밋 데이터(version 6)를 기준으로 WHERE를 검사해서 0행이 됐다.

### version 조건이 없었다면

5번이 `WHERE id = 1`만으로 실행되면 1행이 바뀌고 A 계좌는 balance 1,000,000, reserved 150,000이 된다.

| | balance | reserved |
|---|---|---|
| B가 커밋한 정답 | 900,000 | 0 |
| A가 덮어쓴 값 | 1,000,000 | 150,000 |

B가 뺀 100,000원이 되살아나고, B가 푼 100,000원은 다시 묶인다. B의 변경이 통째로 사라졌다.

### 실험 2: 조건부 UPDATE는 기다렸다가 최신 값 위에 더하는지

실험 1과 같은 처음 상태에서 시작한다. 이번에는 B가 커밋하기 전에 A가 UPDATE를 보낸다.

| 순서 | 세션 | SQL | 의미 |
|---|---|---|---|
| 1 | B | `BEGIN;` `SELECT * FROM opt_accounts WHERE id = 1 FOR UPDATE;` | 계좌 잠금 |
| 2 | B | `UPDATE opt_accounts SET balance = 900000, reserved = 0, version = 6 WHERE id = 1 AND version = 5;` | 정산, 커밋은 아직 |
| 3 | A | `BEGIN;` `UPDATE opt_accounts SET reserved = reserved + 50000 WHERE id = 1 AND balance - reserved >= 50000;` | 변화량으로 50,000원 더 묶기 |
| 4 | B | `COMMIT;` | 커밋 |
| 5 | A | `SELECT * FROM opt_accounts WHERE id = 1;` `COMMIT;` | 결과 확인 |

결과:

```
3번  UPDATE  B가 커밋할 때까지 멈춤
4번 직후 3번  Query OK, 1 row affected (12.45 sec)  Rows matched: 1  Changed: 1
5번  SELECT  balance 900000, reserved 50000, version 6
```

관찰:

- A의 UPDATE는 B가 잡은 X 락 때문에 기다렸다. 12.45초는 B를 커밋하기까지 걸린 사람의 시간이다.
- B가 커밋하자 A는 B가 커밋한 값(reserved 0) 위에 50,000을 더했다. B의 정산과 A의 변경이 모두 남았다.
- version은 6 그대로다. 조건부 UPDATE에 version을 넣지 않았기 때문에, version으로 변경을 감지하는 다른 코드는 A의 변경을 알아채지 못한다.

## 막는 방법과 대가

| 방법 | 막는 방식 | 대가 |
|---|---|---|
| 낙관적 락 (version 조건) | 저장할 때 누가 바꿨으면 실패 | 실패를 다시 시도하거나 사용자에게 알려야 함 |
| 비관적 락 (`FOR UPDATE`) | 읽을 때부터 잠가서 다른 쪽을 기다리게 함 | 읽는 순간부터 커밋까지 락 대기 |
| 조건부 UPDATE | 메모리에서 계산한 결과값 대신 변화량을 보내서, DB가 최신 값으로 계산하게 함 | 규칙이 SQL 안으로 들어가고, 이미 읽어둔 엔티티와 값이 어긋날 수 있음 |

### 조건부 UPDATE

```sql
UPDATE opt_accounts
SET reserved = reserved + 50000
WHERE id = 1
  AND balance - reserved >= 50000;
```

- UPDATE는 최신 커밋 데이터를 읽고 그 행에 X 락을 건다. 그래서 다른 트랜잭션이 먼저 커밋했으면 그 값 위에 더하고, 아직 커밋 전이면 기다렸다가 더한다.
- 실험 2에서 B가 커밋한 reserved 0에 50,000을 더해 balance 900,000, reserved 50,000이 됐다. 두 변경이 모두 남는다.
- 0행이 나오면 그 뜻은 누가 바꿨다가 아니라 조건(잔고)이 맞지 않는다는 것이다.
- 같은 행을 version 조건으로 쓰는 다른 코드가 있다면 `version = version + 1`도 함께 올려야 그쪽이 변경을 알아챈다. 실험 2에서 version이 6 그대로 남은 것이 그 이유다.
- 조건부 UPDATE는 UPDATE부터 커밋까지만 락을 잡아서 보통 대기가 더 짧다.