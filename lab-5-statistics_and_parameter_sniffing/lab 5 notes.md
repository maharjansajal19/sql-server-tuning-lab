# Statistics and Parameter Sniffing

## Concepts 
- **Statistics** describe how values are spread in a column: a histogram of up to 200 steps.
The optimizer uses them to **estimate** how many rows a filter returns, and picks the
plan from that estimate.
- **Parameter sniffing:** the first time a procedure runs, SQL Server builds a plan for that
call's parameter values and caches it. Later calls reuse that plan, even when their
values return very different row counts.
- **Skewed data** makes this hurt. Jon Skeet (22656) owns a huge number of posts; most
users own only a few.

## Part 1: Look at statistics 

```sql
CREATE INDEX IX_Posts_OwnerUserId ON dbo.Posts (OwnerUserId);
```
```sql
-- The histogram: find the step for 22656 and compare its EQ_ROWS with other
steps
DBCC SHOW_STATISTICS ('dbo.Posts', 'IX_Posts_OwnerUserId') WITH HISTOGRAM;
```
EQ_ROWS for 22656 was 11354

```sql
-- When were stats last updated, and how many rows changed since?
SELECT s.name, sp.last_updated, sp.rows, sp.modification_counter
FROM sys.stats s
CROSS APPLY sys.dm_db_stats_properties(s.object_id, s.stats_id) sp
WHERE s.object_id = OBJECT_ID('dbo.Posts');
```

## Part 2: Reproduce parameter sniffing 

SQL Server 2022 and newer include Parameter Sensitive Plan (PSP) optimization, which
can cache several plans and hide this problem. Turn it off for the demo by using an older
compatibility level:

```sql
ALTER DATABASE StackOverflow2010 SET COMPATIBILITY_LEVEL = 150;
```

```sql
CREATE OR ALTER PROCEDURE dbo.usp_PostsByOwner @OwnerUserId int
AS
SELECT Id, Title, Score, CreationDate
FROM dbo.Posts
WHERE OwnerUserId = @OwnerUserId
ORDER BY CreationDate DESC;
GO
-- Find a user with exactly one post
SELECT TOP (1) OwnerUserId
FROM dbo.Posts
GROUP BY OwnerUserId
HAVING COUNT(*) = 1;
```

Now run it in both orders, with SET STATISTICS IO, TIME ON and the actual plan:

```sql
-- Order 1: small user first, then Jon Skeet
EXEC sp_recompile 'dbo.usp_PostsByOwner';
EXEC dbo.usp_PostsByOwner @OwnerUserId = <small user id>; -- seek + key lookup plan gets cached
EXEC dbo.usp_PostsByOwner @OwnerUserId = 22656; -- reuses it: a huge number of key lookups

-- Order 2: Jon Skeet first, then the small user
EXEC sp_recompile 'dbo.usp_PostsByOwner';
EXEC dbo.usp_PostsByOwner @OwnerUserId = 22656; -- scan plan with a big memory grant gets cached
EXEC dbo.usp_PostsByOwner @OwnerUserId = <small user id>; -- reuses it: scans the table for one row
```

Record all four runs. In each plan, check estimated vs actual rows on the index operator:
the estimate always matches whichever user compiled the plan first.


```sql
EXEC dbo.usp_PostsByOwner @OwnerUserId = 8; -- seek + key lookup plan gets cached
```
<img width="1125" height="342" alt="Q1" src="https://github.com/user-attachments/assets/dd2727dd-22e6-4d13-a79a-df250ad66dd5" />
<img width="732" height="382" alt="EP1" src="https://github.com/user-attachments/assets/44ab89e1-5a05-4fce-a212-382d28f17028" />

```sql
EXEC dbo.usp_PostsByOwner @OwnerUserId = 22656; -- reuses it: a huge number of key lookups
```
<img width="1130" height="367" alt="Q2" src="https://github.com/user-attachments/assets/46ac07ee-1ad9-486f-a900-d9eca388e896" />
<img width="743" height="331" alt="EP2" src="https://github.com/user-attachments/assets/74d19974-6a37-4450-aaaa-fc3a02f34c55" />

```sql
EXEC dbo.usp_PostsByOwner @OwnerUserId = 22656; -- scan plan with a big memory grant gets cached
```
<img width="1140" height="368" alt="Q3" src="https://github.com/user-attachments/assets/94decca1-3ec2-473e-8b59-9a6eb0283b54" />
<img width="813" height="360" alt="EP3" src="https://github.com/user-attachments/assets/70f36085-746d-4c13-9fa0-3eaaa0c3529f" />

```sql
EXEC dbo.usp_PostsByOwner @OwnerUserId = 8; -- reuses it: scans the table for one row
```
<img width="1137" height="337" alt="Q4" src="https://github.com/user-attachments/assets/e3a2ed42-70df-478f-9836-fcbaddeefb29" />
<img width="743" height="367" alt="EP4" src="https://github.com/user-attachments/assets/682202df-1b78-4ab1-a2ba-8f83cefea424" />

## Part 3: Try the fixes 

|**Fix**|**How**|**Trade-off**|
|:---:|:---:|:---:|
|Recompile every time|Add OPTION (RECOMPILE) to the query|Best plan every call, but uses CPU on every compile; fine for rarely run procedures|
|Optimize for an average|OPTION (OPTIMIZE FOR (@OwnerUserId UNKNOWN))|One stable "average" plan; may be mediocre for everyone|
|Better index|Make the index cover the query: (OwnerUserId, CreationDate) INCLUDE (Title, Score)|Often the real fix: the seek ischeap for every user and the sort disappears|
|Force a plan|Query Store (Part 4)|No code change; good as an emergency fix in production|
|Let the engine handle it|Compatibility level 160+ (PSP optimization)|Automatic, but only works for some query shapes|

## Part 4: Query Store 

**Query Store** is a built-in "flight recorder" for a database. It saves your queries, their execution plans and their runtime stats (duration, CPU, reads) over time. It's stored inside the database, so unlike the plan cache it survives restarts and sp_recompile. It's available from SQL Server 2016.

It's mainly used to:
- find the most expensive queries
- see when a query's plan changed and it got slower
- force a known good plan
- compare performance before and after a change, such as a new compatibility level

```sql
ALTER DATABASE StackOverflow2010 SET QUERY_STORE = ON;
ALTER DATABASE StackOverflow2010 SET QUERY_STORE (OPERATION_MODE = READ_WRITE);
```
1. Run the procedure a few times in both orders.
2. In SSMS, expand StackOverflow2010 → Query Store and open Top Resource Consuming Queries and Queries With Forced Plans.
3. Find your query, look at its plans, and force the good one:

```sql
SELECT q.query_id, p.plan_id, qt.query_sql_text
FROM sys.query_store_query q
JOIN sys.query_store_query_text qt ON qt.query_text_id = q.query_text_id
JOIN sys.query_store_plan p ON p.query_id = q.query_id
WHERE qt.query_sql_text LIKE N'%OwnerUserId = @OwnerUserId%';

EXEC sp_query_store_force_plan @query_id = <id>, @plan_id = <id>;
-- undo later with sp_query_store_unforce_plan
```

## Clean Up
```sql
DROP INDEX IF EXISTS IX_Posts_OwnerUserId ON dbo.Posts;
ALTER DATABASE StackOverflow2010 SET COMPATIBILITY_LEVEL = 160;
```
