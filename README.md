# SQL Server Performance Tuning Lab
 
Hands-on labs in SQL Server performance tuning and administration, using the StackOverflow2010 database (about 10 GB, data from 2008–2010).
 
Each experiment follows the same loop: **measure → read the plan → change one thing → measure again → write it down.** Logical reads are the main metric, because they don't change with caching or server load.
 
## Labs
 
| Lab | Topic | What it covers |
|---|---|---|
| [0](lab-0-setup/) | Setup | SQL Server, SSMS, sample database, diagnostic tools, baseline backup |
| [1](lab-1-measure/) | Measure first | Logical vs physical reads, CPU and elapsed time, cold vs warm cache |
| [2](lab-2-plans/) | Execution plans | Operators, estimated vs actual rows, plan warnings |
| [3](lab-3-indexing/) | Indexing | Covering, composite, filtered and columnstore indexes, tipping point, write cost |
| [4](lab-4-sargability/) | Sargability | Rewriting predicates, implicit conversions, catch-all searches |
| [5](lab-5-parameter-sniffing/) | Statistics and parameter sniffing | Histograms, reproducing and fixing sniffing, Query Store |
| [6](lab-6-blocking/) | Blocking and deadlocks | Locks, isolation levels, RCSI, deadlock graphs |
| [7](lab-7-dmvs/) | DMVs and health checks | Top queries, index usage, wait stats, First Responder Kit |
| [8](lab-8-admin/) | Administration | Point-in-time restore, integrity checks, Agent jobs, least privilege |
 
## Environment
 
- SQL Server Developer Edition and SQL Server Management Studio
- [StackOverflow2010 database](https://www.brentozar.com/archive/2015/10/how-to-download-the-stack-overflow-database-via-bittorrent/)
- [SQL Server First Responder Kit](https://github.com/BrentOzarULTD/SQL-Server-First-Responder-Kit)
- sp_WhoIsActive, Plan Explorer, statisticsparser.com
 
## Running the labs
 
1. Attach the StackOverflow2010 database and take a baseline backup (Lab 0).
2. Open the lab's folder and read its notes.
3. Run the scripts one step at a time with `SET STATISTICS IO, TIME ON;` and the actual execution plan enabled.
4. Drop the indexes and objects you created before starting the next lab.
 
> **Warning:** Run these only on a machine you own. Some scripts clear caches, change database settings, delete data or cause deadlocks.
 
