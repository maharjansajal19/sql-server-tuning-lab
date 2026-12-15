# Blocking, Isolation Levels and Deadlocks 

## Concepts
- **Locks:** readers take shared (S) locks; writers take exclusive (X) locks. An X lock blocks
other readers and writers until the transaction commits or rolls back.
- **Blocking** is normal and short-lived. It becomes a problem when a transaction stays
open too long.
- **Deadlock:** A waits for B while B waits forA. SQL Server picks a victim, kills its
transaction, and returns error **1205**.

|**Isolation**|**Dirty reads?**|**Blocks readers?**|**Notes**|
|:---:|:---:|:---:|:---:|
|READ UNCOMMITTED / NOLOCK|Yes|No|Can return wrong, missing or duplicate rows|
|READ COMMITTED (default)|No|Yes|Readers wait for writers|
|REPEATABLE READ|No|Yes|Holds read locks until commit|
|SERIALIZABLE|No|Yes|Strictest; most blocking|
|SNAPSHOT|No|No|Reads a consistent snapshot; uses tempdb version store|
|READ COMMITTED SNAPSHOT (RCSI)|No|No|Database setting; readers see the last committed version|

## Experiment A: blocking

```sql
-- Window A: start a transaction and DON'T commit
BEGIN TRAN;
UPDATE dbo.Users SET Reputation = Reputation + 1 WHERE Id = 22656;

-- Window B: this will hang
SELECT Id, Reputation FROM dbo.Users WHERE Id = 22656;

-- Window C: who is blocking whom?
SELECT r.session_id, r.blocking_session_id, r.wait_type,
r.wait_time AS wait_ms, t.text
FROM sys.dm_exec_requests r
CROSS APPLY sys.dm_exec_sql_text(r.sql_handle) t
WHERE r.blocking_session_id <> 0;

EXEC sp_BlitzWho; -- First Responder Kit
EXEC sp_WhoIsActive; -- if installed
```

You should see window B waiting on LCK_M_S , blocked by windowA's session id. Now run
ROLLBACK; in windowA and watch window B finish.

## Experiment B: why NOLOCK is dangerous

```sql
-- Window A
BEGIN TRAN;
UPDATE dbo.Users SET Reputation = 999999999 WHERE Id = 22656;

-- Window B: returns 999999999 — a value that was never committed
SELECT Id, Reputation FROM dbo.Users WITH (NOLOCK) WHERE Id = 22656;

-- Window A
ROLLBACK;
```

Window B showed data that never officially existed. Many support queries use NOLOCK
everywhere; now you can explain the risk.

## Experiment C: RCSI

```sql
ALTER DATABASE StackOverflow2010
SET READ_COMMITTED_SNAPSHOT ON WITH ROLLBACK IMMEDIATE;
```
Repeat Experiment A. Window B now returns immediately, showing the last committed
reputation, with no blocking and no dirty read. The cost: row versions are stored in
tempdb and rows get slightly bigger.

Turn it off afterwards so the other labs behave normally:

```sql
ALTER DATABASE StackOverflow2010
SET READ_COMMITTED_SNAPSHOT OFF WITH ROLLBACK IMMEDIATE;
```

## Experiment D: a deadlock

Run these steps in order, switching windows:

```sql
-- 1. Window A
BEGIN TRAN;
UPDATE dbo.Users SET Reputation = Reputation + 1 WHERE Id = 1;

-- 2. Window B
BEGIN TRAN;
UPDATE dbo.Posts SET Score = Score + 1 WHERE Id = 4;

-- 3. Window A (waits for B)
UPDATE dbo.Posts SET Score = Score + 1 WHERE Id = 4;

-- 4. Window B (waits for A → deadlock)
UPDATE dbo.Users SET Reputation = Reputation + 1 WHERE Id = 1;
```

Within about 5 seconds one window gets error 1205 ("chosen as the deadlock victim").
Run ROLLBACK; in the other window.

## Read the deadlock graph:
- In SSMS: Management → Extended Events → Sessions → system_health →
package0.event_file. Filter on xml_deadlock_report and open the Deadlock tab to
see the picture.
- Or run EXEC sp_BlitzLock; for a readable summary.

In the graph, identify the two processes, the resource each one holds (the ovals with an
X), and which one became the victim.

## Fixes to know 
- Access tables in the same order in every transaction (both windows updating Users
first would never deadlock).
- Keep transactions short: no user input or slow work inside BEGIN TRAN .
- Good indexes, so updates lock fewer rows.
- RCSI, to remove reader/writer blocking.
- Retry logic in the app for error 1205.


