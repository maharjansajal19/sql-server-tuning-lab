# Indexing
## Concepts 
- **Clustered index**: the table itself, stored sorted by its key (here Id ). One per table.
- **Nonclustered index**: a separate, sorted copy of a few columns, plus a pointer back to the clustered key.
- **Key lookup**: the index found the rows but lacks some columns you selected, so SQL Server goes back to the table for each row.
- **Covering index**: the index has every column the query needs (key columns plus INCLUDE columns), so no lookups.
- **Key column order rule**: equality columns first ( = ), then range or ORDER BY columns. Put columns you only return in INCLUDE.
- **Indexes aren't free**. Every insert, update and delete must also update every index, and indexes use disk and memory. A rough guideline is about 5 indexes per table with about 5 columns each, until you have a reason to go further.

## Experiment A: seek + lookup vs covering 
```sql
-- Before: no index on Location → Clustered Index Scan
SELECT Id, DisplayName, Reputation
FROM dbo.Users
WHERE Location = N'Kathmandu, Nepal';
```
<img width="1180" height="351" alt="Q1-1" src="https://github.com/user-attachments/assets/be792405-cdc0-426f-acd2-d3d6606b1a43" />

```sql
-- Step 1: key-only index → Index Seek + Key Lookup
CREATE INDEX IX_Users_Location ON dbo.Users (Location);
-- rerun the query and record reads
```
<img width="1166" height="358" alt="Q1-2" src="https://github.com/user-attachments/assets/5107b954-de74-499f-b79d-3ff9c6826e50" />

```sql
-- Step 2: covering index → Index Seek only
CREATE INDEX IX_Users_Location ON dbo.Users (Location)
INCLUDE (DisplayName, Reputation)
WITH (DROP_EXISTING = ON);
-- rerun and record reads
```
<img width="1145" height="337" alt="Q1-3" src="https://github.com/user-attachments/assets/c480454c-d096-41e2-b716-163c993676ed" />

### There is a sharp drop in logical reads at each step.

## Experiment B: the tipping point

Drop back to the key-only index, then search for a very common location:

```sql
CREATE INDEX IX_Users_Location ON dbo.Users (Location)
WITH (DROP_EXISTING = ON);
```

```sql
SELECT Id, DisplayName, Reputation
FROM dbo.Users
WHERE Location = N'India'; -- many rows
```
<img width="1142" height="337" alt="Q2-1" src="https://github.com/user-attachments/assets/691595a8-c729-41d4-a5a6-be1733ed5cfa" />

```sql
-- Force the index and compare reads
SELECT Id, DisplayName, Reputation
FROM dbo.Users WITH (INDEX (IX_Users_Location))
WHERE Location = N'India';
```
<img width="1162" height="338" alt="Q2-2" src="https://github.com/user-attachments/assets/1bdc17cb-5d60-42b7-a455-3b76e0d7116c" />

The optimizer will likely ignore your index and scan the table, and the forced version will read more pages. Lesson: when a query returns many rows, thousands of key lookups cost more than one scan. The answer is a covering index, not an index hint.

## Experiment C: composite key order

```sql
-- Jon Skeet's answers, newest first
SELECT Id, ParentId, Score, CreationDate
FROM dbo.Posts
WHERE OwnerUserId = 22656
AND PostTypeId = 2
ORDER BY CreationDate DESC;
```
<img width="1133" height="377" alt="Q3-1" src="https://github.com/user-attachments/assets/ca637e4c-4dd0-41ac-ac17-093f336530b5" />

```sql
-- Index 1: wrong order (range column first)
CREATE INDEX IX_Posts_Bad ON dbo.Posts (CreationDate, OwnerUserId);
-- rerun, record reads, check for Sort
```
<img width="1138" height="373" alt="Q3-2" src="https://github.com/user-attachments/assets/932e255e-e8e9-4719-920e-b2636a3a4b0d" />

```sql
-- Index 2: equality columns first, then the ORDER BY column, return columns
included
CREATE INDEX IX_Posts_Owner_Type_Date
ON dbo.Posts (OwnerUserId, PostTypeId, CreationDate)
INCLUDE (ParentId, Score);
-- rerun: expect Index Seek, no Sort, far fewer reads
```
<img width="1137" height="336" alt="Q3-3" src="https://github.com/user-attachments/assets/29f3ed48-0c9e-4965-abcb-45b5816d47cd" />

```sql
DROP INDEX IX_Posts_Bad ON dbo.Posts;
```

## Experiment D: filtered index

```sql
-- Most-viewed questions that have no answers
SELECT TOP (50) Id, Title, ViewCount, CreationDate
FROM dbo.Posts
WHERE PostTypeId = 1 AND AnswerCount = 0
ORDER BY ViewCount DESC;
```
<img width="1140" height="347" alt="Q4-1" src="https://github.com/user-attachments/assets/5dba7bf5-8609-4c70-98ed-1d4dc702017a" />

```sql
CREATE INDEX IX_Posts_Unanswered
ON dbo.Posts (ViewCount DESC)
INCLUDE (Title, CreationDate)
WHERE PostTypeId = 1 AND AnswerCount = 0;
```
<img width="1140" height="346" alt="Q4-2" src="https://github.com/user-attachments/assets/1b644c9e-5bce-4132-af8c-520c06a3da0f" />

A filtered index only stores the rows that match its WHERE , so it's much smaller.

## Experiment E: columnstore for analystics

```sql
SELECT YEAR(CreationDate) AS yr, PostTypeId,
COUNT(*) AS posts, AVG(CAST(Score AS float)) AS avg_score
FROM dbo.Posts
GROUP BY YEAR(CreationDate), PostTypeId;
```
<img width="1172" height="390" alt="Q5-1" src="https://github.com/user-attachments/assets/3ccb5e01-a63d-4255-a30c-683a76f5a49d" />

<img width="1528" height="295" alt="Q5-2" src="https://github.com/user-attachments/assets/2aca8f81-4c09-4f86-bc66-f48e0f466b7f" />

```sql
CREATE NONCLUSTERED COLUMNSTORE INDEX NCCI_Posts_Analytics
ON dbo.Posts (CreationDate, PostTypeId, Score, OwnerUserId);
```
<img width="1160" height="357" alt="Q5-3" src="https://github.com/user-attachments/assets/cd5a767b-df06-4403-8bb4-d517cfc7b0e8" />

<img width="1040" height="315" alt="Q5-4" src="https://github.com/user-attachments/assets/74d52b0f-68c5-49c0-9ca1-b5af06656f4d" />

Columnstore stores each column separately and compressed, which is why reports over millions of rows get so much faster. This also previews how Parquet files work in data engineering.

## Experiment F: the write cost 

```sql
BEGIN TRAN;
UPDATE dbo.Posts SET Score = Score + 1 WHERE OwnerUserId = 22656;
ROLLBACK;
```

Run it once with your Posts indexes in place and look at the plan: every index that contains Score has to be updated too. Then drop the indexes, run it again, and compare the reads.

<img width="1632" height="243" alt="Q6-1" src="https://github.com/user-attachments/assets/514e8361-3666-4278-8d46-434e845e5b7a" />

```sql
DROP INDEX IF EXISTS IX_Users_Location ON dbo.Users;
DROP INDEX IF EXISTS IX_Posts_Owner_Type_Date ON dbo.Posts;
DROP INDEX IF EXISTS IX_Posts_Unanswered ON dbo.Posts;
DROP INDEX IF EXISTS NCCI_Posts_Analytics ON dbo.Posts;
```

<img width="1092" height="260" alt="Q6-2" src="https://github.com/user-attachments/assets/de5c2b6f-5087-46ee-8481-0818c9e55491" />
