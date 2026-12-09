-- 컨테이너를 처음 띄울 때 한 번 실행된다.
-- 실험을 처음 상태로 되돌리려면: docker compose down && docker compose up -d

USE lab;

-- 5.4 격리 수준 (Real MySQL 8.0 1권 그림 5.7 재현용)
CREATE TABLE employees (
    emp_no     INT PRIMARY KEY,
    first_name VARCHAR(20) NOT NULL
);

INSERT INTO employees VALUES (499999, 'Francesca'), (500000, 'Lara');

-- 나중에 쓸 실험용: 외래 키가 있는 부모-자식 테이블 (Securities 사례 1 재현용)
CREATE TABLE accounts (
    id       BIGINT PRIMARY KEY,
    balance  BIGINT NOT NULL,
    reserved BIGINT NOT NULL
);

CREATE TABLE orders (
    id         BIGINT PRIMARY KEY AUTO_INCREMENT,
    account_id BIGINT NOT NULL,
    amount     BIGINT NOT NULL,
    FOREIGN KEY (account_id) REFERENCES accounts (id)
);

INSERT INTO accounts VALUES (1, 500000, 0);
