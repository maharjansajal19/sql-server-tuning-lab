# Admin Basics: Backups, Restores, Jobs and Security

## Concepts
- **Recovery models:** SIMPLE (no log backups; you can only restore to your last full or
differential backup) vs FULL (log backups allow restoring to any point in time).
BULK_LOGGED is a rarely used middle option.
- **Backup types:** full (everything), differential (changes since the last full), log (all
transactions since the last log backup).
- **RPO** (recovery point objective) = how much data you can afford to lose. **RTO**
(recovery time objective) = how long the restore may take. Interviewers love these
two terms.

## Part 1: Points-in-time restore (the main event)

```sql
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
```
Now restore a copy next to the original, stopping just before the delete:

```sql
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
```
Finally, copy the lost rows back into the real database. That's how a real recovery usually
works: restore a copy, then move back only what was lost.

```sql
SET IDENTITY_INSERT StackOverflow2010.dbo.Badges ON;
INSERT INTO StackOverflow2010.dbo.Badges (Id, Name, UserId, Date)
SELECT Id, Name, UserId, Date 
FROM SO2010_Restore.dbo.Badges
WHERE Name = N'Teacher';
SET IDENTITY_INSERT StackOverflow2010.dbo.Badges OFF;
```

If you get an error that Badges has no identity column, just remove the two SET
IDENTITY_INSERT lines.

**Time the whole** restore and record it: that's your RTO for a 10 GB database. Note that
NORECOVERY keeps the database ready for the next backup in the chain, and only the last
step uses RECOVERY .

## Part 2: Verify backups and check integrity

```sql
RESTORE VERIFYONLY 
FROM DISK = 'C:\Program Files\Microsoft SQL Server\MSSQL17.MSSQLSERVER\MSSQL\Backup\SO2010_full.bak'
WITH CHECKSUM;

DBCC CHECKDB('StackOverflow2010') WITH NO_INFOMSGS;
```

## Part 3: Automate with SQL Server Agent

1. In SSMS Object Explorer, right-click **SQL ServerAgent → Start** (set the service to
Automatic in SQL Server Configuration Manager).
2. **New Job** → name it SO2010 - Log backup .
3. Add a **T-SQL step** with a timestamped file name:

```sql
DECLARE @file nvarchar(260) = N'C:\SQLBackups\SO2010_log_' + FORMAT(SYSDATETIME(), 'yyyyMMdd_HHmmss') + N'.trn';
BACKUP LOG StackOverflow2010 TO DISK = @file WITH COMPRESSION, CHECKSUM;
```
4. Add a schedule: every 15 minutes.
5. After an hour, right-click the job → View History and confirm it succeeded.

In real jobs, most DBAs use Ola Hallengren's Maintenance Solution (free) for backups,
index maintenance and integrity checks. Install it and read how its jobs are set up.
When you're done, either keep the log job running or switch back with ALTER DATABASE
StackOverflow2010 SET RECOVERY SIMPLE; . In FULL recovery without log backups, the
log file grows until the disk is full, which is a classic real-world outage.

## Part 4: Security and least privilege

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


The app user can read Posts through the procedure but not directly. That's called
**ownership chaining**, and it's why many companies give apps access only to stored
procedures.
To actually log in as support_reader , the server must allow SQL Server authentication
(**Server Properties → Security → SQL Server and Windows Authentication mode**, then
restart the service). EXECUTE AS works either way.



