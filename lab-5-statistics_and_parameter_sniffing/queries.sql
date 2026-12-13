-- Look at statistics 
CREATE INDEX IX_Posts_OwnerUserId ON dbo.Posts (OwnerUserId);

-- The histogram: find the step for 22656 and compare its EQ_ROWS with other steps 
DBCC SHOW_STATISTICS ('dbo.Posts', 'IX_Posts_OwnerUserId') WITH HISTOGRAM;


-- When were stats last updated, and how many rows changed since?
SELECT s.name, sp.last_updated, sp.rows, sp.modification_counter
FROM sys.stats s 
CROSS APPLY sys.dm_db_stats_properties(s.object_id, s.stats_id) sp 
WHERE s.object_id = OBJECT_ID('dbo.Posts');


-- Reproduce parameter sniffing 

ALTER DATABASE StackOverflow2010 SET COMPATIBILITY_LEVEL = 150;

CREATE OR ALTER PROCEDURE dbo.usp_PostsByOwner @OwnerUserId INT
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

SET STATISTICS IO, TIME ON;

-- Order 1: small user first, then Jon Skeet 
EXEC sp_recompile 'dbo.usp_PostsByOwner';

EXEC dbo.usp_PostsByOwner @OwnerUserId = 8; -- seek + key lookup plan gets cached 

EXEC dbo.usp_PostsByOwner @OwnerUserId = 22656; -- reuses it: a huge number of key lookups 

-- Order 2: Jon Skeet first, then the small user
EXEC sp_recompile 'dbo.usp_PostsByOwner';

EXEC dbo.usp_PostsByOwner @OwnerUserId = 22656; -- scan plan with a big memory grant gets cached 

EXEC dbo.usp_PostsByOwner @OwnerUserId = 8; -- reuses it: scans the table for one row 

-- Query Store 

ALTER DATABASE StackOverflow2010 SET QUERY_STORE = ON;
ALTER DATABASE StackOverflow2010 SET QUERY_STORE (OPERATION_MODE = READ_WRITE)

SELECT q.query_id, p.plan_id, qt.query_sql_text
FROM sys.query_store_query q 
JOIN sys.query_store_query_text qt ON qt.query_text_id = q.query_text_id
JOIN sys.query_store_plan p ON p.query_id = q.query_id
WHERE qt.query_sql_text LIKE N'%OwnerUserId = @OwnerUserId%';

EXEC sp_query_store_force_plan @query_id = 1, @plan_id = 1;
-- undo later with sp_query_store_unforce_plan 

-- clean up 
DROP INDEX IF EXISTS IX_Posts_OwnerUserId ON dbo.Posts;
ALTER DATABASE StackOverflow2010 SET COMPATIBILITY_LEVEL = 160;
