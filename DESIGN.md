# SYSAUX SPM Toolkit — Design & Logic

## Problem

Oracle SYSAUX tablespace grows unbounded from:
- **SQL Plan Management (SMB)**: `SQL$`, `SQLOBJ$`, `SQLOBJ$DATA`, `SQLOBJ$AUXDATA` tables
- **AWR**: `WRH$_*` history tables

On large production databases this can reach 500GB+, with 10M+ baselines.

---

## Architecture

```
sysaux_spm_admin_pkg (User API)
  │
  ├── report_all        → Health check (read-only)
  ├── bulk_cleanup      → Drop baselines in bulk with batching + FRA safety
  ├── run_all           → Legacy cleanup + management
  ├── handle_awr_data   → AWR snapshot purge
  ├── set_awr_policy    → AWR retention/interval settings
  ├── mgmt              → SPM policy tuning
  └── cleanup           → Legacy drop (small DBs)
  │
  └── sysaux_spm_mgmt_pkg (Core Logic)
        ├── cleanup         → Row-by-row drop + shrink
        ├── bulk_cleanup    → BULK COLLECT drop + FRA/dest1 safety + session tuning + improved shrink
        └── mgmnt           → Policy/filter/autopurge management

  submit_bulk_cleanup_job.sql   → DBMS_SCHEDULER job: auto year-by-year + shrink
  p1rds_cleanup_jobs.sql        → Per-year/quarter DBMS_SCHEDULER jobs (P1RDS plan)
```

---

## The TEMP Exhaustion Problem

`DBA_SQL_PLAN_BASELINES` is a **4-table join view**:
```
SQL$  ──┐
SQLOBJ$ ─┤──→  DBA_SQL_PLAN_BASELINES (view)
SQLOBJ$DATA ─┤
SQLOBJ$AUXDATA ──┘
```

With 500GB+ SMB, any `SELECT COUNT(*)` or aggregate on this view materializes massive
intermediate results in TEMP tablespace → `ORA-01652: unable to extend temp segment`.

### Solution

| Operation | Table Used | Why |
|-----------|-----------|-----|
| Aggregate counts | `SYS.SQLOBJ$` + `SYS.SQLOBJ$AUXDATA` with `PARALLEL(8)` | Direct base tables, no TEMP-killing view joins |
| Cursor loops (drop) | `SYS.SQLOBJ$` + `SYS.SQLOBJ$AUXDATA` with `PARALLEL(8)` | BULK COLLECT with configurable LIMIT, no TEMP materialization |

Key: `SYS.SQLOBJ$` column names and flags are stable across 19c+ versions.
`SYS.SQL$` column names vary across patches — we avoid it entirely.

---

## Bulk Cleanup Strategy

### Three-Tier Drop Targets

| Order | Target | Criteria | Risk | Estimated Impact |
|-------|--------|----------|------|-----------------|
| 1st | `NOT_ACCEPTED` | `accepted = 'NO'` AND `created < cutoff` | **Low** — never usable by optimizer | ~10% of space |
| 2nd | `NEVER_EXECUTED` | `last_executed IS NULL` AND `created < cutoff` | **Medium** — accepted but never picked | ~60-70% of space |
| 3rd | `ALL_STALE` | `created < cutoff` AND `fixed = 'NO'` AND (`last_executed IS NULL` OR `last_executed < cutoff`) | **Higher** — review report first | Remaining stale |
| 4th | `ALL_OLD` | `created < cutoff` AND `fixed = 'NO'` | **Highest** — drops working plans | Full reclaim |

### Batch Processing

- `BULK COLLECT ... LIMIT p_batch_size` fetches 1000 `sql_handle` values per round trip
- `DBMS_SPM.DROP_SQL_PLAN_BASELINE(sql_handle, NULL)` drops ALL plans for each handle
- `COMMIT WRITE BATCH NOWAIT` after each batch to minimize redo wait
- Queries use `SYS.SQLOBJ$` + `SYS.SQLOBJ$AUXDATA` with `PARALLEL(8)` hints
- FIXED baselines (`BITAND(flags, 1) = 0`) excluded from ALL_OLD / ALL_STALE
- Progress output at each batch so DBA sees it's working

### Execution Flow

```
report_all (REPORT_ONLY)         ← See current state
    ↓
bulk_cleanup (REPORT_ONLY)       ← Preview candidates per target
    ↓
bulk_cleanup (DROP_ONLY)         ← NOT_ACCEPTED first (safest)
    ↓
bulk_cleanup (DROP_ONLY)         ← NEVER_EXECUTED next
    ↓
bulk_cleanup (DROP_ONLY)         ← ALL_STALE last (aggressive)
    ↓
bulk_cleanup (DROP_AND_SHRINK)   ← Reclaim physical space (ONCE at end)
    ↓
handle_awr_data (PURGE_AND_SHRINK) ← Purge old AWR + shrink WRH$ tables
    ↓
report_all                       ← Verify reclaimed space
```

---

## Shrink Strategy

### Why SHRINK is Needed

`DROP_SQL_PLAN_BASELINE` deletes rows but does NOT release physical space.
Oracle keeps allocated extents = SYSAUX stays the same size.
`ALTER TABLE ... SHRINK SPACE CASCADE` compacts data and releases extents.

### Improved Shrink Logic (v1.4)

The shrink step now:

1. **Per-table error handling**: each table shrinks independently — one failure doesn't stop others
2. **Progress output**: reports each table as it completes, with before/after sizes
3. **Dynamic discovery**: queries `DBA_SEGMENTS` for all SMB tables + LOBs, ranked by size
4. **ROW MOVEMENT**: properly enabled before shrink and disabled after, per table
5. **LOB segments**: shrinks LOBs individually with their own error handling

### SMB Tables Shrunk (in size order)

| Table | Contains | Typically Largest |
|-------|----------|-------------------|
| `SQLOBJ$DATA` | Compiled plan data (LOBs) | Yes — COMP_DATA LOB is the biggest |
| `SQLOBJ$AUXDATA` | Auxiliary plan data | Often 2nd largest |
| `SQLOBJ$` | Plan metadata, flags | Medium |
| `SQL$` | SQL handle metadata | Smaller |
| `SQL$TEXT` | SQL text (LOBs) | Varies |

### LOB Segments Shrunk

| Table.Column | Contains |
|-------------|----------|
| `SQLOBJ$DATA.COMP_DATA` | Compressed plan data (largest LOB) |
| `SQLOBJ$DATA.SPARE2` | Spare LOB column |
| `SQL$TEXT.SQL_TEXT` | Full SQL text |
| `SQL$TEXT.SPARE2` | Spare |
| `SQL$.SPARE2` | Spare |
| `SQLOBJ$.SPARE2` | Spare |
| `SQLOBJ$AUXDATA.SPARE2` | Spare |

### AWR Table Shrink

- Dynamically discovers top 20 `WRH$%` tables by size from `DBA_SEGMENTS`
- Each table shrunk independently with its own error handling
- ROW MOVEMENT enabled/disabled per table

### Shrink Considerations for 500GB+

- **Run off-hours**: SHRINK SPACE CASCADE does online compaction but generates significant I/O
- **One table at a time**: sequential to avoid overwhelming I/O subsystem
- **May take hours**: 500GB of SMB tables with LOBs = expect long runtime
- **Resumable**: if interrupted, re-run — already-shrunk tables will be fast (no-op)
- **Alternative for extreme cases**: if SHRINK is too slow, consider:
  - `ALTER TABLE MOVE` + rebuild indexes (faster but requires downtime/double space)
  - `DBMS_SPACE.OBJECT_DEPENDENT_SEGMENTS` to identify worst offenders first
  - Shrink only the top 3-5 tables by size instead of all

---

## AWR Cleanup Strategy

### Batch Purging

`DBMS_WORKLOAD_REPOSITORY.DROP_SNAPSHOT_RANGE` with a massive range can also exhaust
TEMP/undo. Solution: purge in batches of 1,000 snap_ids with COMMIT between batches.

### AWR Policy

Use `set_awr_policy` to reduce retention (e.g., 180 days) and prevent re-accumulation.

---

## FRA Safety & Time Limit

### Problem

`DBMS_SPM.DROP_SQL_PLAN_BASELINE` is fully redo-logged. Dropping 108M baselines (473GB SMB)
generates 200-500 GB of archive logs. If the FRA (Fast Recovery Area) fills up, the
database hangs waiting for space.

### Solution: `p_max_fra_pct` + `p_max_hours`

After every batch COMMIT, the bulk_cleanup loop checks:

1. **FRA usage**: `SELECT ROUND(space_used*100/NULLIF(space_limit,0)) FROM V$RECOVERY_FILE_DEST`
   - If FRA% >= `p_max_fra_pct` → COMMIT + print SAFETY STOP + EXIT
2. **log_archive_dest_1 usage**: `SELECT percent_full FROM V$ARCHIVE_DEST_STATUS WHERE dest_id = 1`
   - If dest1% >= `p_max_fra_pct` → COMMIT + print SAFETY STOP + EXIT
3. **Elapsed time**: `(SYSDATE - l_start_ts) * 24` hours elapsed
   - If elapsed >= `p_max_hours` → COMMIT + print SAFETY STOP + EXIT

Both are **resumable** — re-run the same command and the cursor only finds remaining
(not-yet-dropped) baselines. No data is lost or duplicated.

### Defaults

| Parameter | Default | Description |
|-----------|---------|-------------|
| `p_max_fra_pct` | 85 | Stop if FRA usage >= 85% (0 = disable) |
| `p_max_hours` | NULL | No time limit (set to e.g. 8 for overnight windows) |

---

## Scheduler Job: Auto Year-by-Year + Shrink

### Problem

Manual year-by-year cleanup requires a DBA to be online for each year window (potentially
8+ sequential runs over multiple nights). A DBMS_SCHEDULER job automates this.

### Solution: `submit_bulk_cleanup_job.sql`

The job script creates a single DBMS_SCHEDULER background job that:

1. **Auto-detects year range**: queries `MIN/MAX(EXTRACT(YEAR FROM created))` from
   `SYS.SQLOBJ$AUXDATA` (single table, no TEMP-killing 4-table join)
2. **Loops oldest→newest**: FOR year IN oldest .. newest
3. **Skips empty years**: EXISTS check on `SQLOBJ$AUXDATA` with `ROWNUM = 1` (instant)
4. **FRA check per year**: queries `V$RECOVERY_FILE_DEST` before starting each year
5. **Calls `bulk_cleanup(DROP_ONLY)`** for each year window
6. **Phase 2 SHRINK**: after all years complete, calls `bulk_cleanup(DROP_AND_SHRINK)`
   once to compact and reclaim physical space

### Execution Flow

```
submit_bulk_cleanup_job.sql
  │
  ├── DBMS_SCHEDULER.DROP_JOB (if exists)
  └── DBMS_SCHEDULER.CREATE_JOB (enabled=TRUE, auto_drop=FALSE)
        │
        └── PLSQL_BLOCK:
              │
              ├── Auto-detect: MIN/MAX year from SQLOBJ$AUXDATA
              │
              ├── Phase 1: FOR y IN oldest .. newest LOOP
              │     ├── Skip if no baselines in year y (EXISTS check)
              │     ├── FRA check → RETURN if over threshold
              │     └── bulk_cleanup(DROP_ONLY, year window, FRA, max_hours)
              │
              └── Phase 2: FRA check → bulk_cleanup(DROP_AND_SHRINK)
```

### Parameters (DEFINE variables in the script)

| Variable | Default | Description |
|----------|---------|-------------|
| `JOB_TARGET` | NOT_ACCEPTED | Which baselines to drop |
| `JOB_BATCH` | 500 | SQL handles per COMMIT batch |
| `JOB_FRA_PCT` | 85 | FRA% safety threshold |
| `JOB_MAX_HOURS` | 8 | Max hours per year window |
| `JOB_NAME` | SYSAUX_BULK_CLEANUP | Scheduler job name |

### Monitoring

The script prints monitoring queries after submission:
- Job status: `DBA_SCHEDULER_RUNNING_JOBS`
- Baseline count: `SELECT COUNT(*) FROM SYS.SQLOBJ$ WHERE obj_type = 2`
- SMB space: `V$SYSAUX_OCCUPANTS`
- Archive log rate: `V$ARCHIVED_LOG`
- Kill if needed: `DBMS_SCHEDULER.STOP_JOB`

---

## Session Tuning (v1.0)

The `bulk_cleanup` procedure sets session-level parameters before the drop loop and restores them afterward.

### Parameters Set Before Drop Loop

| Setting | Value | Purpose |
|---------|-------|---------|
| `ALTER SESSION FORCE PARALLEL QUERY PARALLEL 8` | 8 threads | Prevent optimizer from downgrading PARALLEL hints on base-table scans |
| `ALTER SESSION SET "_serial_direct_read" = ALWAYS` | Direct path | Bypass buffer cache for large base-table scans, avoid cache pollution |
| `ALTER SESSION SET RECYCLEBIN = OFF` | Off | Skip recyclebin overhead during mass DROPs |
| `ALTER SESSION SET DDL_LOCK_TIMEOUT = 300` | 5 minutes | Wait for locks on SHRINK instead of instant `ORA-00054` |
| `COMMIT WRITE BATCH NOWAIT` | Async commit | Batch redo writes and don't wait for log flush |

### Parameters Restored After Drop Loop

| Setting | Restored Value |
|---------|---------------|
| `ALTER SESSION DISABLE PARALLEL QUERY` | Serial |
| `"_serial_direct_read"` | `AUTO` |
| `RECYCLEBIN` | `ON` |
| `DDL_LOCK_TIMEOUT` | `0` |
| `COMMIT_WRITE` | `IMMEDIATE,WAIT` |

---

## Oracle Internal Table Flags Reference

`SYS.SQLOBJ$.flags` bitmask (obj_type = 2 for plan baselines):

| Bit | Value | Meaning |
|-----|-------|---------|
| 0 | 1 | ENABLED |
| 1 | 2 | ACCEPTED |
| 2 | 4 | FIXED |
| 3 | 8 | REPRODUCED |
| 6 | 64 | AUTOPURGE |

Example: `BITAND(flags, 1) = 0` → enabled = NO (disabled)

---

## Configuration Defaults

| Parameter | Default | Description |
|-----------|---------|-------------|
| `p_created_before_months` | 6 | Bulk cleanup cutoff (months) |
| `p_batch_size` | 1000 | SQL handles per commit batch |
| `p_max_fra_pct` | 85 | FRA% and log_archive_dest_1% safety threshold (0=disable) |
| `p_max_hours` | NULL | Time limit per run (NULL=unlimited) |
| `p_retention_weeks` | 26 | SPM auto-purge retention |
| `p_awr_months_to_keep` | 6 | AWR purge retention |
| `p_retention_days` | 180 | AWR policy retention |

---

## Version History

| Version | Changes |
|---------|---------|
| 1.0 | Initial: report_all, cleanup, run_all |
| 1.1 | Added AWR cleanup, set_awr_policy, audit logging |
| 1.4 | Fixed TEMP exhaustion (SQLOBJ$ for aggregates), bulk_cleanup, batch AWR purge, improved shrink, FRA safety auto-stop, max-hours time limit, auto-detect year range scheduler job |
| 1.6 | BULK COLLECT batching (1000/fetch), all queries moved to SYS base tables with PARALLEL(8), FIXED baseline exclusion for ALL_OLD/ALL_STALE, `log_archive_dest_1` safety check, `COMMIT WRITE BATCH NOWAIT`, session tuning (forced parallel, direct path reads, recyclebin off, DDL_LOCK_TIMEOUT), per-year/quarter scheduler jobs (`p1rds_cleanup_jobs.sql`) |
