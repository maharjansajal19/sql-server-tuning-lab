CREATE INDEX IX_Users_CreationDate ON dbo.Users (CreationDate);
CREATE INDEX IX_Users_DisplayName ON dbo.Users (DisplayName);
CREATE INDEX IX_Users_Reputation ON dbo.Users (Reputation);

SET STATISTICS IO, TIME ON;

-- Pattern 1: a function on a date column

-- Bad: YEAR() on the column -> scan
SELECT Id FROM dbo.Users WHERE YEAR(CreationDate) = 2009;

-- Good: a date range -> seek 
SELECT Id FROM dbo.Users
WHERE CreationDate >= '2009-01-01' AND CreationDate < '2010-01-01';

-- Pattern 2: leading wildcard

-- Good: prefix search ->
SELECT Id, DisplayName FROM dbo.Users WHERE DisplayName LIKE N'Jon%';

-- Bad: leading % -> scan (the index is sorted by the first letters)
SELECT Id, DisplayName FROM dbo.Users WHERE DisplayName LIKE N'%son';

-- Pattern 3: math on the column 

--Bad
SELECT Id FROM dbo.Users WHERE Reputation + 100 > 50000;

-- Good
SELECT Id FROM dbo.Users WHERE Reputation > 49900;

-- Pattern 4: implicit conversion (very common in apps)

-- building a small demo table
SELECT 
	Id,
	CAST(CONCAT('ACC', Id) AS VARCHAR(20)) AS AccountCode,
	DisplayName 
INTO dbo.Accounts
FROM dbo.Users;

ALTER TABLE dbo.Accounts ADD CONSTRAINT PK_Accounts PRIMARY KEY (Id);

CREATE INDEX IX_Accounts_Code ON dbo.Accounts (AccountCode);

-- Bad: nvarchar parameter vs varchar column
DECLARE @code NVARCHAR(20) = N'ACC22656';
SELECT Id, DisplayName FROM dbo.Accounts WHERE AccountCode = @code;

-- Good: matching data types
DECLARE @code2 VARCHAR(20) = 'ACC22656';
SELECT Id, DisplayName FROM dbo.Accounts WHERE AccountCode = @code2;

-- Pattern 5: ISNULL/COALESCE on the column

-- Bad 
SELECT Id FROM dbo.Users WHERE ISNULL(DisplayName, N'') = N'Jon Skeet';

-- Good (NULL never equals 'Jon Skeet' anyway)
SELECT Id FROM dbo.Users WHERE DisplayName = N'Jon Skeet';

-- Pattern 6: "catch-all" search procedures

CREATE OR ALTER PROCEDURE dbo.usp_SearchUsers
	@DisplayName nvarchar(40) = NULL,
	@Location	 nvarchar(100) = NULL
AS 
SELECT Id, DisplayName, Location, Reputation
FROM dbo.Users
WHERE (@DisplayName IS NULL OR DisplayName = @DisplayName)
	AND (@Location IS NULL OR Location = @Location);
GO

EXEC dbo.usp_SearchUsers @DisplayName = N'Jon Skeet';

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

-- clean up
DROP INDEX IF EXISTS IX_Users_CreationDate ON dbo.Users;
DROP INDEX IF EXISTS IX_Users_DisplayName ON dbo.Users;
DROP INDEX IF EXISTS IX_Users_Reputation ON dbo.Users;
DROP TABLE IF EXISTS dbo.Accounts;

