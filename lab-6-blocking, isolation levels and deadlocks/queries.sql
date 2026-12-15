-- Experiment A: blocking

-- Window A: start a transaction and DON'T commit 
BEGIN TRAN;
UPDATE dbo.Users SET Reputation = Reputation + 1 WHERE Id = 22656;

-- Window B: this will hang 
SELECT Id, Reputation FROM dbo.Users WHERE Id = 22656;

-- Window C: who is blocking whom?
SELECT r.session_id, r.blocking_session_id, r.wait_type, r.wait_time AS wait_ms, t.text 
FROM sys.dm_exec_requests r 
CROSS APPLY sys.dm_exec_sql_text(r.sql_handle) t 
WHERE r.blocking_session_id <> 0;

EXEC sp_BlitzWho;
EXEC sp_WhoIsActive;

-- Window A
ROLLBACK;

-- Experiment B: why NOLOCK is dangerous

-- Window A 
BEGIN TRAN;
UPDATE dbo.Users SET Reputation = 999999999 WHERE Id = 22656;

-- Window B: return 999999999 - a value that was never committed 
SELECT Id, Reputation FROM dbo.Users WITH (NOLOCK) WHERE Id = 22656;

-- Window A
ROLLBACK;

-- Experiment C: RCSI 
ALTER DATABASE StackOverflow2010
SET READ_COMMITTED_SNAPSHOT ON WITH ROLLBACK IMMEDIATE;

ALTER DATABASE StackOverflow2010
SET READ_COMMITTED_SNAPSHOT OFF WITH ROLLBACK IMMEDIATE;

-- Experiment D: a deadlock

-- 1. Window A
BEGIN TRAN;
UPDATE dbo.Users SET Reputation = Reputation + 1 WHERE Id = 1;

-- 2. Window B
BEGIN TRAN;
UPDATE dbo.Posts SET Score = Score + 1 WHERE Id = 4;

-- 3. Window A (waits for B)
UPDATE dbo.Posts SET Score = Score + 1 WHERE Id = 4;

-- 4. Window B (waits for A -> deadlock) 
UPDATE dbo.Users SET Reputation = Reputation + 1 WHERE Id = 1;

ROLLBACK;

EXEC sp_BlitzLock;
