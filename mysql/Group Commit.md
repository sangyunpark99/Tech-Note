## Group Commit

> 자료: MySQL 8.4 소스 문서 (Background redo log threads), labs/mysql 실험
> 날짜: 2026-12-11

## 질문

- 커밋이 많아지면 fsync도 그만큼 늘어나나?
- 여러 커밋은 어떻게 fsync 한 번으로 묶이나?

리두 로그, write()와 fsync(), innodb_flush_log_at_trx_commit은 [Redo Log](Redo%20Log.md)에 정리했다.

## Group Commit

([Background redo log threads](https://dev.mysql.com/doc/dev/mysql-server/latest/PAGE_INNODB_REDO_LOG_THREADS.html))

- MySQL 8.0부터 커밋 스레드는 fsync()를 직접 하지 않는다.
- 리두 로그의 위치는 LSN(Log Sequence Number)으로 나타낸다. 커밋마다 자기 기록이 끝나는 위치(end_lsn)가 있다.
- log writer 스레드는 로그 버퍼를 OS 버퍼로 복사한다. fsync()는 하지 않는다.
- log flusher 스레드는 fsync()를 하고, 디스크까지 저장된 위치(flushed_to_disk_lsn)를 갱신한다.
- 커밋 스레드는 fsync()가 언제 끝나는지 알 수 없으므로, flushed_to_disk_lsn >= end_lsn 이 될 때까지 잠들어 기다린다. flush notifier 스레드가 조건이 맞은 커밋들을 한꺼번에 깨운다.
- 신호를 놓칠 경우를 대비해, 기다리는 스레드는 최대 대기 시간(기본 1ms)이 지나면 flushed_to_disk_lsn을 직접 다시 확인한다.

![fsync 한 번으로 커밋 4개가 끝나는 과정](images/redo-group-commit-lsn.png)

정리하면 그룹 커밋은 따로 실행되는 단계가 아니라 구조에서 생기는 결과다.

- fsync()는 그 지점까지의 기록 전부를 저장한다.
- 커밋은 자기 fsync()가 아니라 위치를 기다린다. 그래서 다른 커밋이 일으킨 fsync()로도 끝날 수 있다.
- fsync()가 느린 동안 쌓인 커밋들이 다음 fsync() 한 번에 함께 저장된다.

![그룹 커밋은 여러 커밋을 fsync 한 번으로 묶는다](images/redo-group-commit.png)

## 직접 실험한 것

환경: labs/mysql (mysql:8.4 이미지, Mac의 Docker Desktop). 설정은 기본값 그대로다.

### 실험 1: 동시 커밋이 많으면 커밋 1번당 fsync가 줄어드나

같은 수(4,000번)의 커밋을, 연결 1개로 보낼 때와 연결 16개로 나눠 동시에 보낼 때 리두 로그 fsync 횟수를 비교했다. INSERT 하나를 자동 커밋으로 보내므로 INSERT 1번이 커밋 1번이다.

```sql
CREATE TABLE gc_test (id BIGINT AUTO_INCREMENT PRIMARY KEY, v INT);
```

컨테이너 안에서 실행했다 (docker exec -it techbook-mysql bash).

```bash
# 연결 1개로 4,000번
time (yes 'INSERT INTO gc_test(v) VALUES (1);' | head -n 4000 | mysql -uroot -proot lab)

# 연결 16개가 250번씩 동시에 (합계 4,000번)
time (for i in $(seq 16); do yes 'INSERT INTO gc_test(v) VALUES (1);' | head -n 250 | mysql -uroot -proot lab & done; wait)
```

각 실행 전후에 리두 로그 fsync 횟수를 확인했다.

```sql
SHOW GLOBAL STATUS LIKE 'Innodb_os_log_fsyncs';
```

결과:

| | 리두 로그 fsync | 커밋 1번당 fsync | 걸린 시간 | 초당 커밋 |
|---|---|---|---|---|
| 연결 1개 | 35 → 4,575 (4,540번) | 1.14 | 2.01초 | 약 2,000 |
| 연결 16개 | 4,579 → 5,687 (1,108번) | 0.28 | 0.46초 | 약 8,800 |

두 실행 사이에 아무것도 하지 않았는데 4,575 → 4,579로 4번 늘었다. 약 1초마다 하는 백그라운드 flush로 보인다.

관찰:

- 연결 1개일 때는 커밋 1번당 fsync가 약 1번이다. 커밋이 하나씩 오니 묶을 것이 없다.
- 연결 16개일 때는 0.28번이다. fsync 한 번에 커밋 약 3.6개가 함께 저장됐다.
- 같은 4,000번의 커밋이 2.01초에서 0.46초로 4배 넘게 빨라졌다.
- 동시 커밋이 많을수록 그룹 커밋으로 더 많이 묶인다는 것을 확인했다.
- Mac의 Docker 안이라 fsync가 실제 서버 디스크보다 빠를 수 있다. 절대값보다 연결 1개와 16개의 차이를 봐야 한다.
