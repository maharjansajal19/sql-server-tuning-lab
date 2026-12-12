# Sargability

A predicate is **SARGable** (Search ARGument-able) when SQL Server can seek straight to the matching values in an index. If you wrap the column in a function or calculation, SQL Server has to compute it for every row before comparing, so it scans.
The rule: **leave the column bare and do the work on the other side of the =** .

## Setup 
```sql
CREATE INDEX IX_Users_CreationDate ON dbo.Users (CreationDate);
CREATE INDEX IX_Users_DisplayName ON dbo.Users (DisplayName);
CREATE INDEX IX_Users_Reputation ON dbo.Users (Reputation);
SET STATISTICS IO, TIME ON;
```
## Pattern 1: a function on a date column

```sql
-- Bad: YEAR() on the column → scan
SELECT Id FROM dbo.Users WHERE YEAR(CreationDate) = 2009;
```
<img width="1140" height="376" alt="Q1-1" src="https://github.com/user-attachments/assets/12457135-a5ec-4a09-b8dc-1d9e245913d3" />
<img width="520" height="215" alt="EP1-1" src="https://github.com/user-attachments/assets/5d6e6939-96d5-43f5-b836-ccab4b8a5f1d" />

```sql
-- Good: a date range → seek
SELECT Id FROM dbo.Users
WHERE CreationDate >= '2009-01-01' AND CreationDate < '2010-01-01';
```
<img width="1137" height="338" alt="Q1-2" src="https://github.com/user-attachments/assets/2f7a4678-7644-45b3-b40d-17d1fd8b1c28" />
<img width="623" height="336" alt="EP1-2" src="https://github.com/user-attachments/assets/8e6bb21c-f708-4e4c-b5f6-593d16b1e3bb" />

Use >= start and < next-day/next-year. Avoid BETWEEN with dates: it includes the end value, which causes off-by-one-day bugs with times.

## Pattern 2: leading wildcard

```sql
-- Good: prefix search → seek
SELECT Id, DisplayName FROM dbo.Users WHERE DisplayName LIKE N'Jon%';
```
<img width="1162" height="345" alt="Q2-1" src="https://github.com/user-attachments/assets/48bb8504-b047-4857-a09c-ea01d5ac68cc" />
<img width="523" height="255" alt="EP2-1" src="https://github.com/user-attachments/assets/ab4efefd-fa29-4325-ba5c-c946fb22160c" />


```sql
-- Bad: leading % → scan (the index is sorted by the first letters)
SELECT Id, DisplayName FROM dbo.Users WHERE DisplayName LIKE N'%son';
```
<img width="1157" height="336" alt="Q2-2" src="https://github.com/user-attachments/assets/9079fce7-0d74-492c-adca-2f0c7826fae1" />
<img width="473" height="242" alt="EP2-2" src="https://github.com/user-attachments/assets/e98ea184-7007-4123-9c8b-786c98a42385" />

There's no rewrite for '%son' itself. If the business needs "contains" searches, the real fix is full-text search or a different design.

## Pattern 3: math on the column 

```sql
-- Bad
SELECT Id FROM dbo.Users WHERE Reputation + 100 > 50000;
```
<img width="1135" height="340" alt="Q3-1" src="https://github.com/user-attachments/assets/f41802c3-e9a5-4f42-b763-1bea7a7c57bd" />
<img width="442" height="207" alt="EP3-1" src="https://github.com/user-attachments/assets/b4416b7a-d5c4-4880-baaa-d8671efbaf18" />

```sql
-- Good
SELECT Id FROM dbo.Users WHERE Reputation > 49900;
```
<img width="1142" height="337" alt="Q3-2" src="https://github.com/user-attachments/assets/d417a03d-206a-458d-81ec-184b9d33c771" />
<img width="425" height="200" alt="EP3-2" src="https://github.com/user-attachments/assets/4816fb31-cb0a-4f5b-8195-124a8c0e599e" />

## Pattern 4: implicit conversion (very common in apps)

When a varchar column is compared with an nvarchar value, SQL Server has to convert the column, which can turn a seek into a scan. 

Build a small demo table:

```sql
SELECT Id,
  CAST(CONCAT('ACC', Id) AS varchar(20)) AS AccountCode,
  DisplayName
INTO dbo.Accounts
FROM dbo.Users;
ALTER TABLE dbo.Accounts ADD CONSTRAINT PK_Accounts PRIMARY KEY (Id);
CREATE INDEX IX_Accounts_Code ON dbo.Accounts (AccountCode);
```

```sql
-- Bad: nvarchar parameter vs varchar column
DECLARE @code nvarchar(20) = N'ACC22656';
SELECT Id, DisplayName FROM dbo.Accounts WHERE AccountCode = @code;
```
<img width="1125" height="346" alt="Q4-1" src="https://github.com/user-attachments/assets/e6875fe4-a1c3-493d-9b99-eb93439e140a" />
<img width="636" height="350" alt="EP4-1" src="https://github.com/user-attachments/assets/e1a972a3-de51-4e78-9f50-89302cf5ceac" />

In the bad plan, the **yellow warning** on the SELECT operator mentioning CONVERT_IMPLICIT . Depending on the database collation you may get a scan, or a seek with extra work, so compare the reads either way. In real apps this usually comes from C#, Java or Python sending every string as Unicode (nvarchar) by default.

```sql
-- Good: matching data types
DECLARE @code2 varchar(20) = 'ACC22656';
SELECT Id, DisplayName FROM dbo.Accounts WHERE AccountCode = @code2;
```
<img width="1142" height="341" alt="Q4-2" src="https://github.com/user-attachments/assets/cd12793a-6de8-4f5c-8424-393055f50c84" />
<img width="651" height="352" alt="EP4-2" src="https://github.com/user-attachments/assets/75b24ae0-bba5-4dbf-a2c7-8e008800f3c1" />

## Pattern 5: ISNULL / COALESCE on the column

```sql
-- Bad
SELECT Id FROM dbo.Users WHERE ISNULL(DisplayName, N'') = N'Jon Skeet';
```
<img width="1128" height="342" alt="Q5-1" src="https://github.com/user-attachments/assets/01a3cd80-278c-4fb3-b9e3-b95be32e60ef" />
<img width="463" height="225" alt="EP5-1" src="https://github.com/user-attachments/assets/fdde0d8f-ce8c-416b-a29c-8a08cbf50593" />

```sql
-- Good (NULL never equals 'Jon Skeet' anyway)
SELECT Id FROM dbo.Users WHERE DisplayName = N'Jon Skeet';
```
<img width="1128" height="338" alt="Q5-2" src="https://github.com/user-attachments/assets/d67bdf6b-f7ad-4189-8709-73293e44ad1c" />
<img width="447" height="248" alt="EP5-2" src="https://github.com/user-attachments/assets/d085f72d-ae5e-4876-8096-d0c9cd68b024" />


## Pattern 6: "catch-all" search procedures

```sql
CREATE OR ALTER PROCEDURE dbo.usp_SearchUsers
  @DisplayName nvarchar(40) = NULL,
  @Location nvarchar(100) = NULL
AS
SELECT Id, DisplayName, Location, Reputation
FROM dbo.Users
WHERE (@DisplayName IS NULL OR DisplayName = @DisplayName)
  AND (@Location IS NULL OR Location = @Location);
GO

EXEC dbo.usp_SearchUsers @DisplayName = N'Jon Skeet';
```

<img width="1127" height="342" alt="Q6-1" src="https://github.com/user-attachments/assets/7454e333-d4a8-4a2e-8a8d-d755c4eea59c" />
<img width="637" height="391" alt="EP6-1" src="https://github.com/user-attachments/assets/96afc8c6-837d-46d7-b95a-d6752bc42b9a" />

This usually produces one generic plan that scans. Fix 1: add OPTION (RECOMPILE) to the
query so it compiles a plan for the actual values each time. Fix 2 (for very busy
procedures): build dynamic SQL with sp_executesql that only includes the filters that
were passed. 

```sql
-- Fix 1: OPTION (RECOMPILE)
CREATE OR ALTER PROCEDURE dbo.usp_SearchUsers
	@DisplayName NVARCHAR(40) = NULL,
	@Location	 NVARCHAR(100) = NULL
AS 
SELECT Id, DisplayName, Location, Reputation  
FROM dbo.Users
WHERE (@DisplayName IS NULL OR DisplayName = @DisplayName)
	AND (@Location IS NULL OR Location = @Location)
OPTION (RECOMPILE);
GO

EXEC dbo.usp_SearchUsers @DisplayName = N'Jon Skeet';
```
<img width="1132" height="340" alt="Q6-2" src="https://github.com/user-attachments/assets/85e9bc2c-1805-40f8-bf9c-a2192a9073b3" />
<img width="618" height="360" alt="EP6-2" src="https://github.com/user-attachments/assets/be80424c-6651-44ef-bc42-e853359009c6" />

```sql
-- Fix 2: Dynamic SQL
CREATE OR ALTER PROCEDURE dbo.usp_SearchUsers
	@DisplayName NVARCHAR(40) = NULL,
	@Location	 NVARCHAR(100) = NULL
AS 
BEGIN
	SET NOCOUNT ON;

	DECLARE @sql NVARCHAR(MAX) = N'
	SELECT Id, DisplayName, Location, Reputation
	FROM dbo.Users
	WHERE 1 = 1';

	IF @DisplayName IS NOT NULL
		SET @sql += N' AND DisplayName = @DisplayName';

	IF @Location IS NOT NULL
		SET @sql += N' AND Location = @Location';

	EXEC sys.sp_executesql 
		@sql,
		N'@DisplayName NVARCHAR(40), @Location NVARCHAR(100)',
		@DisplayName = @DisplayName,
		@Location = @Location;
END;
GO
```

Each filter combination now gets its own cached plan. Keep the values as parameters and never concatenate them into the string, or you open it to SQL injection. Also, users will need SELECT permission on the table, because dynamic SQL doesn't inherit it through the procedure.

```sql
-- clean up
DROP INDEX IF EXISTS IX_Users_CreationDate ON dbo.Users;
DROP INDEX IF EXISTS IX_Users_DisplayName ON dbo.Users;
DROP INDEX IF EXISTS IX_Users_Reputation ON dbo.Users;
DROP TABLE IF EXISTS dbo.Accounts;
```



