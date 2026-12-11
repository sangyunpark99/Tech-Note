## Redo Log

> 자료: MySQL 8.4 Reference Manual (Redo Log, Log Buffer, Optimizing InnoDB Transaction Management), Real MySQL 8.0 1권 4장
> 날짜: 2026-12-11

## 질문

- InnoDB는 메모리의 페이지를 바꾸는데, 커밋 직후 전원이 꺼져도 어떻게 변경이 남나?
- 커밋할 때 디스크에 무엇을, 어디까지 쓰나?

## Redo Log

- 리두 로그는 크래시 복구 때 끝나지 않은 트랜잭션이 쓴 데이터를 바로잡는 데 쓰는 디스크 기반 자료구조다. ([Redo Log](https://dev.mysql.com/doc/refman/8.4/en/innodb-redo-log.html))
- InnoDB는 UPDATE를 하면 버퍼 풀의 페이지(16KB)를 바꾸고, 데이터 파일에는 나중에 쓴다.

![UPDATE는 버퍼 풀의 페이지를 먼저 바꾼다](images/redo-buffer-pool.png)

- 커밋할 때는 바뀐 페이지 대신, 무엇을 바꿨는지 적은 작은 기록(리두 로그)을 파일 끝에 이어 쓴다. 페이지 방식은 여러 위치에 16KB씩 쓰는 랜덤 쓰기이고, 기록 방식은 한곳에 이어 쓰는 순차 쓰기라 훨씬 빠르다.
- 로그를 먼저 쓰고 데이터는 나중에 쓰는 방식을 WAL(Write-Ahead Logging)이라고 한다.
- 서버가 죽으면 재시작할 때 리두 로그를 다시 적용해서 커밋된 상태로 돌아온다. 데이터 파일에 이미 반영된 지점은 체크포인트로 표시해 두고 그 뒤부터 적용한다.

### write()와 fsync()

![write()와 fsync()의 차이](images/redo-write-fsync.png)

- write()는 OS 메모리(페이지 캐시)에 넣고 바로 끝난다. 디스크에는 OS가 나중에 쓴다.
- fsync()는 OS 메모리의 내용을 지금 디스크까지 쓰고, 다 써야 끝난다.
- write()만 하고 커밋을 끝냈다면, MySQL 프로세스만 죽었을 때는 OS가 나중에 써 주므로 남고, 전원이 꺼지면 OS 메모리와 함께 사라진다.

### innodb_flush_log_at_trx_commit

| 값 | 커밋할 때 | 잃을 수 있는 것 |
|---|---|---|
| 1 (기본값) | write() + fsync() | 없음 |
| 2 | write()만, fsync()는 약 1초마다 | 전원이 꺼지면 최근 약 1초 |
| 0 | 아무것도 안 함, 둘 다 약 1초마다 | MySQL만 죽어도 최근 약 1초 |

- 데이터를 바꾼 트랜잭션은 커밋할 때마다 로그를 디스크에 flush해야 한다. ([Optimizing InnoDB Transaction Management](https://dev.mysql.com/doc/refman/8.4/en/optimizing-innodb-transaction-management.html))
- 1이어야 완전한 ACID를 지킨다. 대신 커밋마다 fsync()를 기다린다.

커밋이 많아질 때 fsync를 줄이는 방법은 [Group Commit](Group%20Commit.md)에 정리했다.
