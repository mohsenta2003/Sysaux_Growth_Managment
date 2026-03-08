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
  ├── bulk_cleanup      → Drop baselines in bulk with batching
  ├── run_all           → Legacy cleanup + management
  ├── handle_awr_data   → AWR snapshot purge
  ├── set_awr_policy    → AWR retention/interval settings
  ├── mgmt              → SPM policy tuning
  └── cleanup           → Legacy drop (small DBs)
  │
  └── sysaux_spm_mgmt_pkg (Core Logic)
        ├── cleanup         → Row-by-row drop + shrink
        ├── bulk_cleanup    → Batched drop + improved shrink
        └── mgmnt           → Policy/filter/autopurge management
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
| Aggregate counts | `SYS.SQLOBJ$` only | Single indexed table, `BITAND(flags,...)` for status, zero joins |
| Cursor loops (drop/alter) | `DBA_SQL_PLAN_BASELINES` | Row-by-row fetch = no TEMP materialization, gives correct column names |

Key: `SYS.SQLOBJ$` column names and flags are stable across 19c+ versions.
`SYS.SQL$` column names vary across patches — we avoid it entirely.

---

## Bulk Cleanup Strategy

### Three-Tier Drop Targets

| Order | Target | Criteria | Risk | Estimated Impact |
|-------|--------|----------|------|-----------------|
| 1st | `NOT_ACCEPTED` | `accepted = 'NO'` AND `created < cutoff` | **Low** — never usable by optimizer | ~10% of space |
| 2nd | `NEVER_EXECUTED` | `last_executed IS NULL` AND `created < cutoff` AND `fixed = 'NO'` | **Medium** — accepted but never picked | ~60-70% of space |
| 3rd | `ALL_STALE` | `created < cutoff` AND `fixed = 'NO'` AND (`last_executed IS NULL` OR `last_executed < cutoff`) | **Higher** — review report first | Remaining stale |

### Batch Processing

- Cursor fetches one `sql_handle` at a time (no TEMP)
- `DBMS_SPM.DROP_SQL_PLAN_BASELINE(sql_handle, NULL)` drops ALL plans for that handle
- COMMIT every N sql_handles (default 500) to avoid undo exhaustion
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
| `p_batch_size` | 500 | SQL handles per commit batch |
| `p_retention_weeks` | 53 | SPM auto-purge retention |
| `p_awr_months_to_keep` | 6 | AWR purge retention |
| `p_retention_days` | 180 | AWR policy retention |

---

## Version History

| Version | Changes |
|---------|---------|
| 1.0 | Initial: report_all, cleanup, run_all |
| 1.1 | Added AWR cleanup, set_awr_policy, audit logging |
| 1.4 | Fixed TEMP exhaustion (SQLOBJ$ for aggregates), bulk_cleanup, batch AWR purge, improved shrink |
