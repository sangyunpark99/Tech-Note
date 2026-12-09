## REPEATABLE READ

> Real MySQL 8.0 1권 176~183쪽, MySQL 8.4 공식 문서

MYSQL InnoDB의 스토리지 엔진은 격리 수준을 기본적으로 REPEATABLE READ를 가진다.  
그 이유는 MYSQL 서버에서 바이너리 로그를 가지기 때문이다. (확인 필요: 문장 기반 복제가 안전하게 동작하려면 필요했다는 맥락으로 보인다. 공식 문서로 확인하기)  

REPEATABLE READ 격리 수준을 통해 기존 READ COMMITTED 격리 수준에서 발생했던 NON-REPEATABLE READ 문제가 발생하지 않는다.  
그 이유는 InnoDB 스토리지 엔진은 트랜잭션이 Rollback 될 상황을 대비하여 변경 전 백업 데이터를 undo 영역에 저장하는 MVCC를 사용하기 때문이다.  

언두 영역에 백업하는 쪽은 데이터를 **변경하는** 트랜잭션이다. UPDATE를 실행하는 트랜잭션이 바뀌기 전 값을 언두 영역에 남긴다.  
데이터를 **읽는** 트랜잭션은 아무것도 백업하지 않는다. 자신이 볼 수 있는 버전이 아니면 언두 영역을 따라가 이전 버전을 읽는다. 그래서 동일 트랜잭션 내에서는 동일한 결과를 보장할 수 있다.  

모든 InnoDB 트랜잭션은 고유한 트랜잭션 번호(순차 증가)를 가지고, undo 영역에 백업된 모든 레코드에는 변경을 발생시킨 트랜잭션의 번호가 포함되어 있다.  

언두 영역의 데이터는 그 버전을 읽어야 할 수도 있는 트랜잭션이 실행 중이면 삭제할 수 없다.  
예를 들어 아래 그림에서 트랜잭션 10이 끝나지 않았다면, 트랜잭션 12가 남긴 언두(Lara)는 트랜잭션 10이 읽어야 하므로 삭제할 수 없다.  
그래서 오래 실행되는 트랜잭션이 하나라도 있으면 언두 영역이 계속 쌓인다.  

SQL 표준에서는 REPEATABLE READ에서 PHANTOM READ가 발생할 수 있다. 하지만 InnoDB는 잠금 읽기에서 넥스트 키 락으로 PHANTOM READ를 막는다. (아래 실험으로 확인)

## NON-REPEATABLE READ 방지 원리
![NON_REPEATABLE_READ_방지_원리.png](images/NON_REPEATABLE_READ_%EB%B0%A9%EC%A7%80_%EC%9B%90%EB%A6%AC.png)

## 일반 SELECT와 잠금 읽기(SELECT ... FOR UPDATE)의 차이

`SELECT .. FOR UPDATE` 쿼리는 SELECT 하는 레코드에 쓰기 잠금을 걸어야 하는데, 언두 레코드에는 잠금을 걸 수 없다.  
`SELECT .. FOR UPDATE`나 `SELECT ... LOCK IN SHARE MODE`(MySQL 8.0부터는 `FOR SHARE`)로 조회되는 레코드는 **언두 영역의 변경 전 데이터를 가져오는 것이 아닌 현재 레코드의 값을 가져오게 된다.**  

| | 일반 SELECT | SELECT ... FOR UPDATE |
|---|---|---|
| 읽는 버전 | 자신의 스냅샷 (필요하면 언두 영역에서) | 현재 최신 커밋 값 |
| 잠금 | 없음 | X 락 (레코드, 범위 조회면 그 사이의 틈까지) |

## PHANTOM READ

### 책의 두 설명이 다르다
- 176쪽 격리 수준 비교표: REPEATABLE READ의 PHANTOM READ 칸이 발생(InnoDB는 없음)으로 되어 있다. 본문도 InnoDB는 독특한 특성 때문에 REPEATABLE READ에서도 PHANTOM READ가 발생하지 않는다고 설명한다.
- 182쪽 그림 5.7: B가 `FOR UPDATE`로 두 번 조회하는 사이에 A가 INSERT하고 커밋하자, 결과가 1건에서 2건으로 늘어난다.

### PHANTOM READ 발생 원리 (책 그림 5.7, SQL 표준 관점의 설명)
![PHANTOM_READ_발생_원리.png](images/PHANTOM_READ_%EB%B0%9C%EC%83%9D_%EC%9B%90%EB%A6%AC.png)

### 실험 1: 그림 5.7을 InnoDB에서 그대로 재현 (FOR UPDATE → FOR UPDATE)
환경: MySQL 8.4.11, `@@transaction_isolation` = REPEATABLE-READ ([labs/mysql](../labs/mysql/README.md))

예측: (실험 전에 적은 것)

| 순서 | 세션 B (trx 1807) | 세션 A (trx 1808) |
|---|---|---|
| 1 | `START TRANSACTION;` | |
| 2 | `SELECT * FROM employees WHERE emp_no >= 500000 FOR UPDATE;` → 1건 (Lara) | |
| 3 | | `START TRANSACTION;` |
| 4 | | `INSERT INTO employees VALUES (500001, 'Georgi');` → **대기** |

A가 대기하는 동안 `performance_schema.data_locks`를 조회했다.

```
| trx  | index_name | lock_type | lock_mode          | lock_status | lock_data              |
| 1807 | NULL       | TABLE     | IX                 | GRANTED     | NULL                   |
| 1808 | NULL       | TABLE     | IX                 | GRANTED     | NULL                   |
| 1807 | PRIMARY    | RECORD    | X                  | GRANTED     | supremum pseudo-record |
| 1807 | PRIMARY    | RECORD    | X,REC_NOT_GAP      | GRANTED     | 500000                 |
| 1808 | PRIMARY    | RECORD    | X,INSERT_INTENTION | WAITING     | supremum pseudo-record |
```

- `IX`: 테이블 단위의 의도 락. 이 테이블의 어떤 행에 X 락을 걸겠다는 표시라서 서로 충돌하지 않는다.
- B의 `X,REC_NOT_GAP` on `500000`: 500000 레코드 자체만 잠근다. 앞쪽의 틈은 잠그지 않는다.
- B의 `X` on `supremum pseudo-record`: supremum은 인덱스 맨 끝에 있는 가상의 레코드다. `REC_NOT_GAP`이 없는 `X`는 넥스트 키 락이므로, 500000 뒤부터 인덱스 끝까지의 틈이 잠긴다.
- A의 `X,INSERT_INTENTION` **WAITING**: 500001을 넣으려고 삽입 의도 락을 요청했지만, 그 자리가 B의 넥스트 키 락 범위 안이라 대기한다.

### 실험 2: 일반 SELECT → FOR UPDATE
환경: 실험 1과 같다. DB를 초기화한 뒤 진행했다.

예측: (실험 전에 적은 것)

| 순서 | 세션 B | 세션 A | 결과 |
|---|---|---|---|
| 1 | `START TRANSACTION;`<br>`SELECT * FROM employees WHERE emp_no >= 500000;` | | 1건 (Lara) |
| 2 | | `START TRANSACTION;`<br>`INSERT INTO employees VALUES (500001, 'Georgi');`<br>`COMMIT;` | 대기 없이 바로 성공 |
| 3 | `SELECT * FROM employees WHERE emp_no >= 500000;` | | 1건 (Lara) |
| 4 | `SELECT * FROM employees WHERE emp_no >= 500000 FOR UPDATE;` | | **2건 (Lara, Georgi)** |

- 1: 일반 SELECT는 잠금을 걸지 않고 스냅샷을 만들어 읽는다. 그래서 A의 INSERT를 막는 잠금이 없다.
- 3: A가 커밋했지만, 같은 트랜잭션 안의 일반 SELECT는 1에서 만든 스냅샷을 계속 읽는다. 그래서 여전히 1건이다.
- 4: `FOR UPDATE`는 언두 레코드에 잠금을 걸 수 없어서 현재 레코드를 읽는다. 그래서 A가 커밋한 Georgi까지 보여 2건이 된다.

같은 트랜잭션에서 같은 조건으로 조회했는데, 일반 SELECT는 1건을, `FOR UPDATE`는 2건을 읽었다. PHANTOM READ가 발생했다.

### 결론
| B의 첫 조회 | A의 INSERT | B의 `FOR UPDATE` 결과 | 이유 |
|---|---|---|---|
| `FOR UPDATE` (실험 1) | 대기 | 1건 | 넥스트 키 락이 500000 뒤의 틈을 잠근다 |
| 일반 SELECT (실험 2) | 바로 성공 | 2건 | 일반 SELECT는 잠금이 없고, `FOR UPDATE`는 현재 레코드를 읽는다 |

InnoDB의 REPEATABLE READ에서 `FOR UPDATE`끼리는 넥스트 키 락 때문에 PHANTOM READ가 발생하지 않는다. 176쪽 설명과 같다.  
PHANTOM READ는 일반 SELECT로 먼저 읽고 `FOR UPDATE`로 다시 읽을 때 발생한다. 일반 SELECT는 첫 조회 때 만든 스냅샷을 계속 읽고, `FOR UPDATE`는 지금 커밋돼 있는 최신 레코드를 읽기 때문이다.  
그래서 그림 5.7의 현상은 첫 조회가 `FOR UPDATE`일 때가 아니라 일반 SELECT일 때 실제로 일어난다.

## 공식 문서로 추가 확인한 것

### 1. 스냅샷은 언제 만들어지나?
[Consistent Nonlocking Reads](https://dev.mysql.com/doc/refman/8.4/en/innodb-consistent-read.html)
- REPEATABLE READ에서는 같은 트랜잭션 안의 일반 SELECT가 모두 **그 트랜잭션의 첫 번째 일반 SELECT가 만든 스냅샷**을 읽는다.
- 즉 스냅샷은 `BEGIN`(`START TRANSACTION`) 시점이 아니라 **첫 번째 일반 SELECT 시점**에 만들어진다.
- 스냅샷 시점을 앞당기려면 트랜잭션을 커밋하고 다시 SELECT 하거나, `START TRANSACTION WITH CONSISTENT SNAPSHOT`을 쓴다.

실험 2와 연결: 1단계의 첫 SELECT가 스냅샷을 만들었기 때문에, A가 커밋한 뒤인 3단계에서도 같은 스냅샷(1건)을 읽었다.

### 2. 스냅샷은 SELECT에만 적용된다 (UPDATE, DELETE는 아니다)
[Consistent Nonlocking Reads](https://dev.mysql.com/doc/refman/8.4/en/innodb-consistent-read.html)
- 스냅샷은 트랜잭션 안의 SELECT에 적용되고, UPDATE나 DELETE 같은 DML에는 반드시 적용되지 않는다.
- 그래서 다른 트랜잭션이 방금 커밋한 행을 SELECT로는 볼 수 없어도, UPDATE나 DELETE로는 그 행에 영향을 줄 수 있다.
- 문서의 예시: SELECT COUNT로는 0건이었는데, 같은 조건의 DELETE는 다른 트랜잭션이 커밋한 행 여러 개를 삭제한다.

Securities 사례 1과 연결: 계좌를 일반 SELECT로 읽으면 스냅샷 값을 보지만, UPDATE는 최신 레코드에 적용된다. 읽은 값과 쓰는 대상의 시점이 다르기 때문에, 스냅샷 값으로 계산한 결과로 최신 레코드를 덮어쓰면 Lost Update가 생긴다.

### 3. 잠금 읽기는 어떤 락을 거나?
[Locks Set by Different SQL Statements](https://dev.mysql.com/doc/refman/8.4/en/innodb-locks-set.html)
- 잠금 읽기, UPDATE, DELETE는 SQL을 처리하면서 **스캔한 모든 인덱스 레코드**에 락을 건다. WHERE 조건에 맞지 않는 행이어도 스캔했다면 잠긴다.
- 이 락은 보통 넥스트 키 락이라서, 레코드 바로 앞의 틈에 INSERT하는 것도 막는다.
- 유니크 인덱스를 유니크한 조건으로 찾으면(예: `WHERE emp_no = 500000`) 찾은 레코드만 잠그고 그 앞의 틈은 잠그지 않는다.
- 그 밖의 조건(범위 조건 등)이나 유니크하지 않은 인덱스는 스캔한 범위에 갭 락이나 넥스트 키 락을 걸어 다른 세션의 INSERT를 막는다.

실험 1과 연결: 범위 조건(`>= 500000`)이라서 500000 뒤부터 인덱스 끝(supremum)까지 넥스트 키 락이 걸렸고, 그래서 500001 INSERT가 대기했다.

### 4. 기본 격리 수준과 바이너리 로그
[Transaction Isolation Levels](https://dev.mysql.com/doc/refman/8.4/en/innodb-transaction-isolation-levels.html)
- InnoDB의 기본 격리 수준은 REPEATABLE READ다.
- READ COMMITTED에서는 row 기반 바이너리 로그만 지원한다. `binlog_format=MIXED`로 READ COMMITTED를 쓰면 서버가 자동으로 row 기반 로그를 쓴다.
- READ COMMITTED에서는 갭 락을 쓰지 않기 때문에(외래 키 검사와 중복 키 검사 제외) 다른 세션이 틈에 새 행을 넣을 수 있어 PHANTOM READ가 생길 수 있다.

정리: 문서에는 기본값이 REPEATABLE READ인 이유가 바이너리 로그 때문이라고 직접 적혀 있지 않다. 다만 READ COMMITTED가 문장(statement) 기반 바이너리 로그를 지원하지 않는다는 점에서, 책이 말한 바이너리 로그와의 관계를 짐작할 수 있다. (추론)
