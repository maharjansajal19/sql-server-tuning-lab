-- Point-in-time restore (the main event)

USE master;
ALTER DATABASE StackOverflow2010 SET RECOVERY FULL;

-- 1. Full backup (starts the log chain)
BACKUP DATABASE StackOverflow2010
TO DISK = 'C:\Program Files\Microsoft SQL Server\MSSQL17.MSSQLSERVER\MSSQL\Backup\SO2010_full.bak' 
WITH COMPRESSION, CHECKSUM, STATS = 10;

-- 2. Make a change, then a differential backup
UPDATE StackOverflow2010.dbo.Users SET Location = N'Kathmandu, Nepal' WHERE Id = 1;
BACKUP DATABASE StackOverflow2010
TO DISK = 'C:\Program Files\Microsoft SQL Server\MSSQL17.MSSQLSERVER\MSSQL\Backup\SO2010_diff.bak'
WITH DIFFERENTIAL, COMPRESSION, CHECKSUM;

-- 3. Note the time, then make a "mistake"
SELECT COUNT(*) AS teacher_badges FROM StackOverflow2010.dbo.Badges WHERE NAME = N'Teacher';

SELECT SYSDATETIME() AS before_mistake; -- WRITE THIS TIME DOWN 
WAITFOR DELAY '00:00:05';

DELETE FROM StackOverflow2010.dbo.Badges WHERE NAME = N'Teacher';

-- 4. Log backup (captures the delete too)
BACKUP LOG StackOverflow2010
TO DISK = 'C:\Program Files\Microsoft SQL Server\MSSQL17.MSSQLSERVER\MSSQL\Backup\SO2010_log1.trn'
WITH COMPRESSION, CHECKSUM;

-- Restore a copy next to the original
-- Find the logical file names
RESTORE FILELISTONLY FROM DISK = 'C:\Program Files\Microsoft SQL Server\MSSQL17.MSSQLSERVER\MSSQL\Backup\SO2010_full.bak';

RESTORE DATABASE SO2010_Restore
FROM DISK = 'C:\Program Files\Microsoft SQL Server\MSSQL17.MSSQLSERVER\MSSQL\Backup\SO2010_full.bak'
WITH MOVE 'StackOverflow2010' TO 'C:\Program Files\Microsoft SQL Server\MSSQL17.MSSQLSERVER\MSSQL\DATA\SO2010_Restore.mdf',
	MOVE 'StackOverflow2010_log' TO 'C:\Program Files\Microsoft SQL Server\MSSQL17.MSSQLSERVER\MSSQL\DATA\SO2010_Restore_log.ldf',
	NORECOVERY, STATS = 10;

RESTORE DATABASE SO2010_Restore
FROM DISK = 'C:\Program Files\Microsoft SQL Server\MSSQL17.MSSQLSERVER\MSSQL\Backup\SO2010_diff.bak' WITH NORECOVERY;

RESTORE LOG SO2010_Restore
FROM DISK = 'C:\Program Files\Microsoft SQL Server\MSSQL17.MSSQLSERVER\MSSQL\Backup\SO2010_log1.trn'
WITH STOPAT = '2026-12-17 20:38:27.757', RECOVERY;

-- Check: the badges are back in the copy 
SELECT COUNT(*) FROM SO2010_Restore.dbo.Badges WHERE Name = N'Teacher';

-- Finally copy the lost rows back into the real database
SET IDENTITY_INSERT StackOverflow2010.dbo.Badges ON;
INSERT INTO StackOverflow2010.dbo.Badges (Id, Name, UserId, Date)
SELECT Id, Name, UserId, Date 
FROM SO2010_Restore.dbo.Badges
WHERE Name = N'Teacher';
SET IDENTITY_INSERT StackOverflow2010.dbo.Badges OFF;

-- Verify backups and check integrity
RESTORE VERIFYONLY 
FROM DISK = 'C:\Program Files\Microsoft SQL Server\MSSQL17.MSSQLSERVER\MSSQL\Backup\SO2010_full.bak'
WITH CHECKSUM;

DBCC CHECKDB('StackOverflow2010') WITH NO_INFOMSGS;

-- Security and least privilege 

-- A read-only support login 
CREATE LOGIN support_reader WITH PASSWORD = N'Reader@123'; -- choose a strong password
USE StackOverflow2010;

CREATE USER support_reader FOR LOGIN support_reader;
ALTER ROLE db_datareader ADD MEMBER support_reader;

EXECUTE AS USER = 'support_reader';
SELECT TOP (5) Id, DisplayName FROM dbo.Users; -- works
UPDATE dbo.Users SET Reputation = 1 WHERE Id = 1; -- fails: permission denied
REVERT;

-- An app user that can ONLY run one procedure
CREATE USER app_user WITHOUT LOGIN;
GRANT EXECUTE ON dbo.usp_PostsByOwner TO app_user; -- procedure from lab 5 

EXECUTE AS USER = 'app_user';
EXEC dbo.usp_PostsByOwner @OwnerUserId = 22656; -- works
SELECT TOP (5) * FROM dbo.Posts; -- fails
REVERT;
