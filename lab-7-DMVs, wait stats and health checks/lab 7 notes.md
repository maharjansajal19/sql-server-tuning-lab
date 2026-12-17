# DMVs, Wait Stats and Health Checks
DMVs (Dynamic Management Views) are system views that show what SQL Server is
doing and has done since it last restarted. Most of their numbers reset on restart, so
always note the server's uptime

## Step 1: Generate some workload
Run your Lab 1 queries and the Lab 5 procedure 10–20 times each, so the DMVs have
something to show.

## Step 2: Top queries by reads 

```sql
SELECT TOP (10)
	qs.execution_count,
	qs.total_logical_reads,
	qs.total_logical_reads / qs.execution_count AS avg_reads,
	qs.total_worker_time / qs.execution_count / 1000 AS avg_cpu_ms,
	SUBSTRING(st.text, (qs.statement_start_offset / 2) + 1,
	((CASE qs.statement_end_offset WHEN - 1 THEN DATALENGTH(st.text)
	ELSE qs.statement_end_offset END - qs.statement_start_offset) / 2)
	+ 1) AS statement_text,
	qp.query_plan 
FROM sys.dm_exec_query_stats qs 
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) st 
CROSS APPLY sys.dm_exec_query_plan(qs.plan_handle) qp 
ORDER BY qs.total_logical_reads DESC;
```
Click a query_plan value to open its plan. Sort by total_worker_time too: total cost
shows what hurts the server most; average cost shows which single query is worst.

## Step 3: Index usages - find useless indexes 
Create a couple of indexes from Lab 3 first, run some queries, then:

```sql
SELECT OBJECT_NAME(i.object_id) AS table_name, i.name AS index_name,
	us.user_seeks, us.user_scans, us.user_lookups, us.user_updates 
FROM sys.indexes i 
LEFT JOIN sys.dm_db_index_usage_stats us 
	ON us.object_id = i.object_id AND us.index_id = i.index_id
	AND us.database_id = DB_ID()
WHERE OBJECTPROPERTY(i.object_id, 'IsUserTable') = 1 
ORDER BY us.user_updates DESC;
```
An index with many user_updates but zero seeks, scans and lookups costs you on every
write and helps nothing. It's a candidate to drop, but only after watching it over a full
business cycle (month-end reports!).

## Missing index suggestions - and why not to trust them blindly
```sql
SELECT d.statement AS table_name, d.equality_columns, d.inequality_columns,
	d.included_columns, s.user_seeks, s.avg_user_impact 
FROM sys.dm_db_missing_index_details d 
JOIN sys.dm_db_missing_index_groups g ON g.index_handle = d.index_handle 
JOIN sys.dm_db_missing_index_group_stats s ON s.group_handle = g.index_group_handle 
ORDER BY s.user_seeks * s.avg_user_impact DESC; 
```
These suggestions are a starting point. They don't consider indexes you already have (so
they suggest near-duplicates), they don't think about the right column order or sort
needs, and they ignore the write cost. Always merge them with existing indexes and test
them the Lab 3 way.

## Step 5: Wait stats - what is the server waiting on?

```sql
EXEC sp_BlitzFirst @SinceStartup = 1; -- waits since restart, harmless waits filtered out 
EXEC sp_BlitzFirst @Seconds = 30; -- what's happening right now
```

|**Wait Type**|**Usually Means**|
|:---:|:---:|
|PAGEIOLATCH_*|Reading data pages from disk: not enough memory, or queries reading too much|
|LCK_M_*|Blocking (Lab 6)|
|CXPACKET / CXCONSUMER|Parallel queries: often big scans that need indexes|
|SOS_SCHEDULER_YIELD|CPU pressure|
|WRITELOG|Slow transaction log writes|
|RESOURCE_SEMAPHORE|Queries waiting for memory grants (big sorts/hashes)|

## Step 6: The full health check

```sql
EXEC sp_Blitz; --server-wide health and config problems
EXEC sp_BlitsCache @SortOrder = 'reads'; --most expensive cached queries, with warnings 
EXEC sp_BlitzIndex @DatabaseName = 'StackOverflow2010'; --index problems in one database
```
Read the Priority column in sp_Blitz: low numbers are urgent. For each of the top 5
findings, open its URL and read the explanation.

## Deliverable: a one-page health report
Write this up for your laptop instance:
1. Server version, uptime, memory and CPU settings
2. Top 3 waits and what they mean
3. Top 3 queries by reads, with one fix each
4. Index findings: unused, missing and duplicate
5. Top 5 sp_Blitz findings and what you'd do about each

This report format is exactly what a DBA delivers to a client.


