SET STATISTICS IO, TIME ON;

-- Experiment A: seek + lookup vs covering

-- Before: no index on Location -> Clustered Index Scan
SELECT Id, DisplayName, Reputation
FROM dbo.Users
WHERE Location = N'Kathmandu, Nepal';

-- Step 1: key-only index -> Index Seek + Key Lookup
CREATE INDEX IX_Users_Location ON dbo.Users (Location);
-- rerun the query and record reads

-- Step 2: covering index -> Index Seek only 
CREATE INDEX IX_Users_Location ON dbo.Users (Location)
INCLUDE (DisplayName, Reputation)
WITH (DROP_EXISTING = ON);
-- rerun and record reads

-- Experiment B: the tipping point

CREATE INDEX IX_Users_Location ON dbo.Users (Location)
WITH (DROP_EXISTING = ON);

SELECT Id, DisplayName, Reputation
FROM dbo.Users
WHERE Location = N'India'; -- many row

-- Force the index and compare reads
SELECT Id, DisplayName, Reputation
FROM dbo.Users WITH (INDEX (IX_Users_Location))
WHERE Location = N'India';

-- Experiment C: composite key order

-- Jon Skeet's answer, newest first 
SELECT Id, ParentId, Score, CreationDate
FROM dbo.Posts
WHERE OwnerUserId = 22656 AND PostTypeId = 2
ORDER BY CreationDate DESC;

-- Index 1: wrong order (range column first)
CREATE INDEX IX_Posts_Bad ON dbo.Posts (CreationDate, OwnerUserId);
-- rerun, record reads, check for Sort

-- Index 2: equality columns first, then the ORDER BY column, return columns included
CREATE INDEX IX_Posts_Owner_Type_Date
ON dbo.Posts (OwnerUserId, PostTypeId, CreationDate)
INCLUDE (ParentId, Score);
-- rerun: expect Index Seek, no Sort, far fewer reads

DROP INDEX IX_Posts_Bad ON dbo.Posts;

-- Experiment D: filtered index

-- Most-viewed questions that have no answers
SELECT TOP (50) Id, Title, ViewCount, CreationDate 
FROM dbo.Posts
WHERE PostTypeId = 1 AND AnswerCount = 0
ORDER BY ViewCount DESC;

CREATE INDEX IX_Posts_Unanswered
ON dbo.Posts (ViewCount DESC)
INCLUDE (Title, CreationDate)
WHERE PostTypeId = 1 and AnswerCount = 0;

EXEC sp_BlitzIndex @DatabaseName = 'StackOverflow2010', @TableName = 'Posts';

-- Experiment E: columnstore for analystics 

SELECT 
	YEAR(CreationDate) AS yr, 
	PostTypeId, 
	COUNT(*) AS posts,
	AVG(CAST(Score AS float)) AS avg_score
FROM dbo.Posts
GROUP BY YEAR(CreationDate), PostTypeId;

CREATE NONCLUSTERED COLUMNSTORE INDEX NCCI_Posts_Analystics
ON dbo.Posts (CreationDate, PostTypeId, Score, OwnerUserId);

-- Experiment F: the write cost

BEGIN TRAN;
UPDATE dbo.Posts SET Score = Score + 1 WHERE OwnerUserId = 22656;
ROLLBACK;

DROP INDEX IF EXISTS IX_Users_Location ON dbo.Users;
DROP INDEX IF EXISTS IX_Posts_Owner_Type_Date ON dbo.Posts;
DROP INDEX IF EXISTS IX_Posts_Unanswered ON dbo.Posts;
DROP INDEX IF EXISTS NCCI_Posts_Analystics ON dbo.Posts;
