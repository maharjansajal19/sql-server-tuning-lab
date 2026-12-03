# Reading SQL Server Execution Plans — Lab 2 Notes

Hands-on notes from reading execution plans in SSMS against the **StackOverflow2010** sample database.

Three exercises:

| # | Question | Key lesson |
|---|----------|-----------|
| [E1](#e1--why-a-scan-and-not-a-seek) | Why did a simple `WHERE` do a clustered index **scan**? | A seek needs an index whose **leading key** matches the predicate |
| [E2](#e2--join-type-and-the-biggest-arrow) | What **join type**? Where's the **biggest arrow**? | Hash joins, early aggregation, bitmap filters, spills from bad estimates |
| [E3](#e3--sorts-and-memory-grants) | Is there a **Sort**? What's its **memory grant**? | How memory grants are sized, read, and eliminated |

Plus: [Estimated vs Actual plans (Ctrl + L vs Ctrl + M)](#estimated-vs-actual-plans-ctrl--l-vs-ctrl--m) and a [cheat sheet](#cheat-sheet).

---

## How to read a plan (quick primer)

- **Read right → left.** Data flows from the leaf operators (scans/seeks) on the right toward `SELECT` on the left.
- **Arrow thickness = rows.** In an actual plan it's actual rows; in an estimated plan it's estimated rows.
- **`X of Y (Z%)`** under an operator (actual plans only) = actual rows **of** estimated rows. Far from 100% means a bad estimate.
- **Cost %** is *always* the optimizer's estimate — even in an actual plan. It is not measured time.
- **Operator times** in **Row mode** are cumulative: each operator's time includes its children.
- **⚠ Yellow triangle** = warning (spill, implicit conversion, excessive grant, missing stats…). Hover to read it.
- **F4** opens the Properties pane for the selected operator — most of the useful detail lives there.

---

## E1 — Why a scan and not a seek?

```sql
SELECT Id, DisplayName
FROM dbo.Users
WHERE Location = N'India';
```

<img width="720" height="451" alt="L2-EP1" src="https://github.com/user-attachments/assets/7f2fe62e-f89b-4218-af68-a1cb65437068" />

### What happened

The plan showed a **Clustered Index Scan** on `PK_Users_Id` doing all the work — no seek.

### Why

- `dbo.Users` has a clustered index on **`Id`**, so rows are physically ordered by `Id`.
- Rows with `Location = 'India'` are scattered throughout that order (Id 5, Id 9832, Id 1204551…).
- There is **no index with `Location` as its leading key**, so SQL Server has nowhere to jump to. It must read every row and test the filter.

**How to confirm in the plan:** select the scan → F4 → the filter appears under **`Predicate`** (applied to every row read), *not* under **`Seek Predicate`** (used to navigate the index).

### Fix — a covering nonclustered index

```sql
CREATE NONCLUSTERED INDEX IX_Users_Location
ON dbo.Users (Location)
INCLUDE (DisplayName);
```

- `Location` as the key → the optimizer can **seek** straight to the `'India'` range.
- `INCLUDE (DisplayName)` → the index **covers** the query, so no key lookups.
- `Id` comes for free — every nonclustered index carries the clustering key.

Expected result: **Index Seek** on `IX_Users_Location`.

### Other reasons you might still see a scan

1. **Tipping point (non-covering index).** With an index on `(Location)` only, each match needs a **key lookup** to fetch `DisplayName`. When many rows match, the optimizer may decide thousands of random lookups cost more than one sequential scan — and scanning is the right call. Adding `INCLUDE` removes the dilemma.
2. **Implicit conversion.** If the column were `VARCHAR` (with a SQL collation) and the literal `N'India'`, SQL Server has to convert the column side, which can block a seek. Look for a `CONVERT_IMPLICIT` warning. (In StackOverflow2010 `Location` is `NVARCHAR`, so this wasn't the cause.)

### Measure it

```sql
SET STATISTICS IO ON;
SELECT Id, DisplayName FROM dbo.Users WHERE Location = N'India';
```

Compare **logical reads** before and after the index — it should drop dramatically.

---

## E2 — Join type and the biggest arrow

```sql
SELECT TOP (20) u.DisplayName, COUNT(*) AS answers
FROM dbo.Users u
JOIN dbo.Posts p ON p.OwnerUserId = u.Id
WHERE p.PostTypeId = 2
GROUP BY u.DisplayName
ORDER BY answers DESC;
```

### Actual plan (Ctrl + M)

<img width="1852" height="377" alt="L2-EP2" src="https://github.com/user-attachments/assets/9eed3567-66fd-4b38-86d4-5f9788d155e7" />

Plan, right → left:

```
Posts  Clustered Index Scan (98%)  2,632,009 of 2,642,740
  → Parallelism (Repartition)
  → Hash Match (Aggregate)         ← early/partial aggregation: 2.63M → 155,626
  → Bitmap (Bitmap Create)         ← filter pushed to Users scan
  → Hash Match (Inner Join)  ⟵  Users Clustered Index Scan (1%)  156,274 of 299,398
  → Parallelism (Repartition)
  → Hash Match (Aggregate)  ⚠      119,973 of 31,945 (375%)
  → Compute Scalar
  → Sort (Top N Sort)              116 of 20
  → Parallelism (Gather Streams)
  → Top → SELECT ⚠
```

### Answer 1 — Join type: **Hash Match (Inner Join)**

Why the optimizer chose a hash join:

- **No index on `Posts.OwnerUserId`.** Nested Loops would need one to seek into Posts per user; without it every loop would be a scan.
- **Neither input is sorted on the join key.** Posts is ordered by `Posts.Id`, Users by `Users.Id`. Merge Join would require sorting both sides.
- **Both inputs are large.** Hash joins handle big unsorted inputs well — at the price of a **memory grant** for the hash table.

### Answer 2 — Biggest arrow: **Posts Clustered Index Scan → 2,632,009 rows**

- It is **98 % of the estimated cost** and ~2.63 s of the ~2.84 s total.
- The whole `Posts` table is read; `PostTypeId = 2` is applied as a residual **Predicate** on every row.
- Same root cause as E1: no index leads with the filtered column.

### Other things the plan reveals

1. **Early (partial) aggregation.** The Hash Match (Aggregate) *before* the join groups by `OwnerUserId`, shrinking 2.63 M rows to 155,626 so the join has far less work. The optimizer split `COUNT(*)` into a pre-join partial count and a post-join final count.
2. **Bitmap filter.** `Bitmap Create` builds a filter from the OwnerUserIds and pushes it into the Users scan, so users with no answers are discarded early (156,274 actual vs 299,398 estimated).
3. **A second aggregate.** Because the query groups by `DisplayName` (not unique), another Hash Match (Aggregate) runs after the join. Its estimate is badly off: **119,973 actual vs 31,945 estimated (375 %)**.
4. **Warnings.** The ⚠ on that aggregate is most likely a **spill to tempdb** — the memory grant was sized for ~32 K rows and ~120 K arrived. The ⚠ on `SELECT` is usually about the memory grant. *(Hover each to confirm.)*

### Fix — index the filter + join key

```sql
CREATE NONCLUSTERED INDEX IX_Posts_PostTypeId_OwnerUserId
ON dbo.Posts (PostTypeId, OwnerUserId);
```

- **Seek** straight to `PostTypeId = 2` instead of scanning everything.
- Rows come out **already sorted by `OwnerUserId`**, enabling a cheap Stream Aggregate and possibly a Merge Join.
- The arrow is still ~2.6 M rows (that many answers exist), but read from a narrow 2-column index instead of the full clustered index.

Alternative if you only ever query answers — a **filtered index**:

```sql
CREATE NONCLUSTERED INDEX IX_Posts_Answers_OwnerUserId
ON dbo.Posts (OwnerUserId)
WHERE PostTypeId = 2;
```

> ⚠ Filtered index caveats: queries using a parameter (`@PostTypeId`) instead of the literal `2` may not use it, and data modifications require specific SET options (`ANSI_NULLS`, `QUOTED_IDENTIFIER`, etc.) to be ON.

Measure with `SET STATISTICS IO, TIME ON` — watch Posts logical reads and whether the spill warning disappears.

---

## Estimated vs Actual plans (Ctrl + L vs Ctrl + M)

### Estimated plan of E2 (Ctrl + L)

<img width="1822" height="360" alt="L2-EP2-2" src="https://github.com/user-attachments/assets/137b3dbd-df27-4595-895f-1348c2ed8e62" />

Same **shape** and same **Cost %** as the actual plan — the optimizer chose the plan before execution. What's **missing**:

- No `X of Y` actual row counts
- No operator times
- **No ⚠ warnings** — spills and grant problems only exist at runtime

### Comparison

| | **Ctrl + L** — Estimated | **Ctrl + M** — Actual |
|---|---|---|
| Runs the query? | ❌ No | ✅ Yes (toggle on, then F5) |
| Row counts | Estimated only | Actual vs estimated |
| Per-operator time | ❌ | ✅ |
| Spill / memory warnings | ❌ | ✅ |
| Speed | Instant | As slow as the query |

### How to use Ctrl + L

1. Write or **highlight** the query (only the highlighted part is planned).
2. Press **Ctrl + L** (or toolbar → *Display Estimated Execution Plan*).
3. Hover operators for estimated rows, `Predicate` vs `Seek Predicate`, and cost.

### When Ctrl + L is the right tool

- **Slow/heavy queries** — see scan vs seek and join types without waiting or loading the server.
- **`UPDATE` / `DELETE` on production** — see the plan without changing any data.
- **Testing a new index** — create it, Ctrl + L, check if the scan became a seek.
- **Comparing rewrites** — highlight both versions; SSMS shows *Query cost (relative to the batch)*.

> **Limitation:** an estimated plan is wrong exactly when it matters most. The 375 % misestimate and the spill in E2 are invisible in Ctrl + L. **Ctrl + L for a quick look, Ctrl + M for the truth.**

---

## E3 — Sorts and memory grants

```sql
SELECT Id, DisplayName, Reputation
FROM dbo.Users
ORDER BY Reputation DESC;
```

### The plan

```
Users Clustered Index Scan (19%)  299,398 of 299,398
  → Sort (81%)                     299,398 of 299,398
  → SELECT
```

<img width="1880" height="831" alt="L2-EP3" src="https://github.com/user-attachments/assets/7511a515-495a-42cf-953f-5d48cfb40ddf" />

### Is there a Sort? **Yes — 81 % of the cost.**

The clustered index is ordered by `Id`; the query wants `ORDER BY Reputation`. No structure stores rows in that order, so SQL Server reads everything and sorts it in memory.

What the Sort's properties show:

- **Estimates are perfect** — 299,398 of 299,398 (100 %), so the grant was sized correctly.
- **No ⚠** on the Sort → no spill.
- **Estimated Row Size: 59 B** — this drives the grant size.
- **Memory Fractions Input 1 / Output 1** → the Sort receives 100 % of the query's grant (it's the only memory-consuming operator).
- **Time 0.506 s** includes the 0.131 s scan below it (Row mode is cumulative) → the sort itself ≈ 0.37 s.

### Where the memory grant lives: **the `SELECT` operator**, not the Sort

Click **SELECT** → **F4** → expand **MemoryGrantInfo**.

| Property | Value (KB) | Meaning |
|---|---|---|
| **RequiredMemory** | 512 | Minimum needed just to start the sort |
| **DesiredMemory** | 41,112 (~40 MB) | What the optimizer calculated it needs (rows × row size + overhead) |
| **RequestedMemory** | 41,112 | What it asked for — not capped |
| **GrantedMemory** | 41,112 | What it got — everything |
| **GrantWaitTime** | 0 | Didn't wait in the memory queue |
| **MaxUsedMemory** | 21,040 (~20.5 MB) | What the Sort actually used |
| **MaxQueryMemory** | 1,364,008 (~1.3 GB) | Ceiling any single query can get on this server |
| **Serial…Memory** | same | DOP = 1, so serial = parallel numbers |

### Granted 40 MB vs used 20.5 MB — why ~2×?

- For variable-length columns (`DisplayName` is `NVARCHAR`), the optimizer can't know actual lengths, so it **assumes they're half of their declared max**.
- Real display names are shorter → estimated row size (59 B) is larger than reality.
- Sorts also reserve some headroom.

~50 % usage is **normal**. SSMS raises the *Excessive Grant* warning only when a query uses a small fraction (roughly under 10 %) — hence "No issues found".

### Why grants matter

| Situation | Symptom |
|---|---|
| **Grant too small** (MaxUsed hits Granted) | Spill to tempdb, ⚠ on Sort/Hash — e.g. E2's 375 % misestimate |
| **Grant too large** | Memory reserved but unused; under concurrency other queries queue with **`RESOURCE_SEMAPHORE`** waits and **GrantWaitTime > 0** |

One 40 MB grant is harmless. Fifty concurrent copies (e.g. many users running the same report at once) is not.

### Other useful SELECT properties seen

- **Optimization Level: TRIVIAL** — only one sensible plan, so full cost-based optimization was skipped.
- **RetrievedFromCache: true** — plan reused from the plan cache.
- **CardinalityEstimationModelVersion: 160** — SQL Server 2022 CE.
- **Memory Grant: 40 MB** — rounded display of GrantedMemory.

### Fix — remove the Sort entirely

```sql
CREATE NONCLUSTERED INDEX IX_Users_Reputation
ON dbo.Users (Reputation DESC)
INCLUDE (DisplayName);
```

Expected after re-running with Ctrl + M:

- **Index Scan** on `IX_Users_Reputation` (still reads all rows — there's no `WHERE` — but already in order)
- **No Sort operator**
- **No Memory Grant / MemoryGrantInfo** on SELECT — no sort or hash means no grant needed

> SQL Server can scan an index backwards, so this works even without `DESC` in the definition; `DESC` just makes intent obvious. (Backward scans can't go parallel — irrelevant at this size.)

---

## Cheat sheet

| You see… | It usually means… | Typical fix |
|---|---|---|
| Clustered Index Scan + filter under **Predicate** | No index leads with the filtered column | Nonclustered index on that column (+ `INCLUDE`) |
| Index Seek + many **Key Lookups** | Index isn't covering | Add needed columns via `INCLUDE` |
| Scan despite a usable index | Tipping point — too many lookups | Make the index covering |
| `CONVERT_IMPLICIT` warning | Data type mismatch column vs literal/param | Match the types |
| **Hash Match (Join)** on big inputs | No index on join key, unsorted inputs | Index the join column |
| `X of Y` far from 100 % | Bad cardinality estimate | Update stats, simplify predicates |
| ⚠ on Sort / Hash Match | Spill to tempdb — grant too small | Fix the estimate, or remove the sort/hash with an index |
| Sort operator | Requested order doesn't match any index | Index keyed on the `ORDER BY` columns |
| Huge Granted vs tiny MaxUsed | Excessive grant | Fix estimates; avoid oversized `VARCHAR`/`NVARCHAR` declarations |
| GrantWaitTime > 0 | Queries queuing for memory (`RESOURCE_SEMAPHORE`) | Reduce grants / concurrency |


