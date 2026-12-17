-- Top queries by reads 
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

-- Index usage - find useless indexes 
SELECT OBJECT_NAME(i.object_id) AS table_name, i.name AS index_name,
	us.user_seeks, us.user_scans, us.user_lookups, us.user_updates 
FROM sys.indexes i 
LEFT JOIN sys.dm_db_index_usage_stats us 
	ON us.object_id = i.object_id AND us.index_id = i.index_id
	AND us.database_id = DB_ID()
WHERE OBJECTPROPERTY(i.object_id, 'IsUserTable') = 1 
ORDER BY us.user_updates DESC;


-- Missing index suggestions - and why not to trust them blindly 
SELECT d.statement AS table_name, d.equality_columns, d.inequality_columns,
	d.included_columns, s.user_seeks, s.avg_user_impact 
FROM sys.dm_db_missing_index_details d 
JOIN sys.dm_db_missing_index_groups g ON g.index_handle = d.index_handle 
JOIN sys.dm_db_missing_index_group_stats s ON s.group_handle = g.index_group_handle 
ORDER BY s.user_seeks * s.avg_user_impact DESC; 

-- Wait stats - what is the server waiting on?
EXEC sp_BlitzFirst @SinceStartup = 1; -- waits since restart, harmless waits filtered out 
EXEC sp_BlitzFirst @Seconds = 30; -- what's happening right now 

-- The full health check 
EXEC sp_Blitz; --server-wide health and config problems
EXEC sp_BlitsCache @SortOrder = 'reads'; --most expensive cached queries, with warnings 
EXEC sp_BlitzIndex @DatabaseName = 'StackOverflow2010'; --index problems in one database 
