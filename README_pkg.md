# SYSAUX SPM & AWR Admin Package

## Overview
Oracle PL/SQL packages for managing SYSAUX tablespace, including:
- **SQL Plan Management (SPM)** baselines cleanup and shrink
- **AWR (Automatic Workload Repository)** snapshot purging

---

## Architecture Map

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                           USER INTERFACE                                     │
│                      sysaux_spm_admin_pkg                                    │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                              │
│  ┌────────────┐ ┌──────────┐ ┌────────┐ ┌────────────────┐ ┌──────────────┐ │
│  │ report_all │ │ run_all  │ │  mgmt  │ │handle_awr_data │ │set_awr_policy│ │
│  │            │ │          │ │        │ │                │ │              │ │
│  │ • Summary  │ │ • SPM    │ │• Policy│ │ • AWR Report   │ │ • Report     │ │
│  │ • Detailed │ │   Mgmt   │ │• Filter│ │ • AWR Purge    │ │ • Retention  │ │
│  │ • SPM Stats│ │ • SPM    │ │• Auto  │ │ • AWR Shrink   │ │ • Interval   │ │
│  │ • AWR Stats│ │   Clean  │ │  purge │ │                │ │              │ │
│  └─────┬──────┘ └────┬─────┘ └───┬────┘ └───────┬────────┘ └──────┬───────┘ │
│         │                 │                 │                   │           │
└─────────┼─────────────────┼─────────────────┼───────────────────┼───────────┘
          │                 │                 │                   │
          ▼                 ▼                 ▼                   ▼
┌─────────────────────────────────────────────────────────────────────────────┐
│                           CORE LOGIC LAYER                                   │
│                      sysaux_spm_mgmt_pkg                                     │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                              │
│         ┌─────────────────────┐         ┌─────────────────────┐             │
│         │       cleanup       │         │        mgmnt        │             │
│         │                     │         │                     │             │
│         │ • Report baselines  │         │ • Report config     │             │
│         │ • Drop unused       │         │ • Adjust policy     │             │
│         │ • Shrink SMB tables │         │ • Set filters       │             │
│         │                     │         │ • Toggle autopurge  │             │
│         └──────────┬──────────┘         └──────────┬──────────┘             │
│                    │                               │                        │
└────────────────────┼───────────────────────────────┼────────────────────────┘
                     │                               │
                     ▼                               ▼
┌─────────────────────────────────────────────────────────────────────────────┐
│                         ORACLE SYSTEM PACKAGES                               │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                              │
│   ┌─────────────┐    ┌─────────────────────────┐    ┌─────────────────────┐ │
│   │   DBMS_SPM  │    │ DBMS_WORKLOAD_REPOSITORY│    │    DBMS_OUTPUT      │ │
│   │             │    │                         │    │                     │ │
│   │ • DROP_SQL  │    │ • DROP_SNAPSHOT_RANGE   │    │ • PUT_LINE          │ │
│   │ • ALTER_SQL │    │ • AWR_REPORT_*          │    │                     │ │
│   │ • CONFIGURE │    │                         │    │                     │ │
│   └─────────────┘    └─────────────────────────┘    └─────────────────────┘ │
│                                                                              │
└─────────────────────────────────────────────────────────────────────────────┘
                                     │
                                     ▼
┌─────────────────────────────────────────────────────────────────────────────┐
│                           DATABASE OBJECTS                                   │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                              │
│  ┌─────────────────┐  ┌─────────────────┐  ┌─────────────────────────────┐  │
│  │   SMB Tables    │  │   AWR Tables    │  │      Logging Table          │  │
│  │                 │  │                 │  │                             │  │
│  │ • SYS.SQL$      │  │ • SYS.WRH$_*    │  │ • SYSAUX_SPM_REPORT_LOG     │  │
│  │ • SYS.SQL$TEXT  │  │   (20+ tables)  │  │ • SYSAUX_SPM_REPORT_LOG_SEQ │  │
│  │ • SYS.SQLOBJ$*  │  │                 │  │                             │  │
│  └─────────────────┘  └─────────────────┘  └─────────────────────────────┘  │
│                                                                              │
│                        SYSAUX TABLESPACE                                     │
└─────────────────────────────────────────────────────────────────────────────┘
```

---

## Procedure Flow Diagram

```
                              ┌─────────────────┐
                              │   User Calls    │
                              └────────┬────────┘
                                       │
           ┌───────────────────────────┼───────────────────────────┐
           │                           │                           │
           ▼                           ▼                           ▼
   ┌───────────────┐          ┌───────────────┐          ┌─────────────────┐
   │  report_all   │          │    run_all    │          │ handle_awr_data │
   │               │          │               │          │                 │
   │ SUMMARY or    │          │ p_include_awr │          │ AWR-Only Mode   │
   │ DETAILED      │          │ = YES / NO    │          │                 │
   └───────┬───────┘          └───────┬───────┘          └────────┬────────┘
           │                          │                           │
           │                 ┌────────┴────────┐                  │
           │                 │                 │                  │
           │                 ▼                 ▼                  │
           │         ┌─────────────┐   ┌─────────────┐            │
           │         │  SPM Flow   │   │  AWR Flow   │◄───────────┘
           │         └──────┬──────┘   └──────┬──────┘
           │                │                 │
           ▼                ▼                 ▼
   ┌─────────────────────────────────────────────────────────────┐
   │                      MODE SELECTION                         │
   ├─────────────────────────────────────────────────────────────┤
   │                                                             │
   │  SPM MODES:              │  AWR MODES:                      │
   │  ┌────────────────┐      │  ┌─────────────────┐             │
   │  │ REPORT_ONLY    │──────┼──│ REPORT_ONLY     │──► Report   │
   │  └────────────────┘      │  └─────────────────┘             │
   │  ┌────────────────┐      │  ┌─────────────────┐             │
   │  │ DROP_ONLY      │──────┼──│ PURGE           │──► Delete   │
   │  └────────────────┘      │  └─────────────────┘             │
   │  ┌────────────────┐      │  ┌─────────────────┐             │
   │  │ DROP_AND_SHRINK│──────┼──│ PURGE_AND_SHRINK│──► Reclaim  │
   │  └────────────────┘      │  └─────────────────┘             │
   │                                                             │
   └─────────────────────────────────────────────────────────────┘
                              │
                              ▼
                    ┌─────────────────┐
                    │  Log to Table   │
                    │  SYSAUX_SPM_    │
                    │  REPORT_LOG     │
                    └─────────────────┘
```

---

## Quick Start
```sql
-- 1. Setup (run once)
@0-setup_sysaux_spm.sql

-- 2. Enable output
SET SERVEROUTPUT ON SIZE UNLIMITED

-- 3. Run report
EXEC sysaux_spm_admin_pkg.report_all;
```

## Packages

### sysaux_spm_admin_pkg (Main Interface)
| Procedure | Description |
|-----------|-------------|
| `report_all` | Full report (SPM + AWR) with summary or detailed view |
| `run_all` | Run management + cleanup (SPM and optionally AWR) |
| `mgmt` | SPM management only (policy/thresholds) |
| `cleanup` | SPM cleanup only (drop/shrink) |
| `bulk_cleanup` | Bulk baseline drop for large 500GB+ databases (year-by-year windowing) |
| `handle_awr_data` | AWR snapshot management (report/purge/shrink) |
| `set_awr_policy` | Set AWR retention and snapshot interval |

### sysaux_spm_mgmt_pkg (Core Logic)
- `mgmnt`: Policy adjustment, filters, autopurge
- `cleanup`: Baseline drop and shrink operations
- `bulk_cleanup`: BULK COLLECT baseline drop with PARALLEL(8) scans, FRA + dest1 safety, session tuning, COMMIT WRITE BATCH NOWAIT

## Procedures & Parameters

### report_all
```sql
PROCEDURE report_all(
  p_spool_path   IN VARCHAR2 DEFAULT NULL,    -- Optional spool file path
  p_detail_level IN VARCHAR2 DEFAULT 'SUMMARY' -- 'SUMMARY' or 'DETAILED'
);
```

### run_all (SPM + AWR)
```sql
PROCEDURE run_all(
  p_cleanup_mode         IN VARCHAR2 DEFAULT 'REPORT_ONLY',  -- 'REPORT_ONLY', 'DROP_ONLY', 'DROP_AND_SHRINK'
  p_exclude_autopurge_no IN VARCHAR2 DEFAULT 'YES',
  p_mgmt_mode            IN VARCHAR2 DEFAULT 'REPORT',       -- 'REPORT', 'ADJUST', 'FILTERS', 'AUTOPURGE'
    p_retention_weeks      IN NUMBER   DEFAULT 26,
  p_space_budget_pct     IN NUMBER   DEFAULT 10,
  p_capture_schema       IN VARCHAR2 DEFAULT NULL,
  p_exclude_sql_like     IN VARCHAR2 DEFAULT NULL,
  p_include_awr          IN VARCHAR2 DEFAULT 'NO',           -- 'YES' to include AWR cleanup
  p_awr_months_to_keep   IN NUMBER   DEFAULT 6,              -- AWR retention in months
  p_awr_mode             IN VARCHAR2 DEFAULT 'REPORT_ONLY'   -- 'REPORT_ONLY' or 'PURGE'
);
```

### handle_awr_data
```sql
PROCEDURE handle_awr_data(
  p_months_to_keep IN NUMBER   DEFAULT 6,          -- Keep snapshots newer than this
  p_mode           IN VARCHAR2 DEFAULT 'REPORT_ONLY' -- 'REPORT_ONLY' or 'PURGE'
);
```

### set_awr_policy
```sql
PROCEDURE set_awr_policy(
  p_retention_days    IN NUMBER   DEFAULT 180,         -- AWR retention in days (180=6 months)
  p_interval_minutes  IN NUMBER   DEFAULT NULL,        -- Snapshot interval (NULL=keep current, min 10)
  p_mode              IN VARCHAR2 DEFAULT 'REPORT_ONLY' -- 'REPORT_ONLY' or 'APPLY'
);
```

### bulk_cleanup
```sql
PROCEDURE bulk_cleanup(
  p_mode                  IN VARCHAR2 DEFAULT 'REPORT_ONLY',  -- 'REPORT_ONLY', 'DROP_ONLY', 'DROP_AND_SHRINK'
  p_target                IN VARCHAR2 DEFAULT 'NOT_ACCEPTED', -- 'NOT_ACCEPTED', 'NEVER_EXECUTED', 'ALL_STALE', 'ALL_OLD'
  p_created_before_months IN NUMBER   DEFAULT 6,              -- Upper bound: baselines created before N months ago
  p_created_after_months  IN NUMBER   DEFAULT NULL,           -- Lower bound: baselines created after N months ago (NULL=no limit)
  p_batch_size            IN NUMBER   DEFAULT 1000,           -- sql_handles per BULK COLLECT + COMMIT batch
  p_max_fra_pct           IN NUMBER   DEFAULT 85,             -- Stop if FRA or log_archive_dest_1 usage exceeds this % (0=disable)
  p_max_pga_pct           IN NUMBER   DEFAULT 75,             -- Stop if PGA Memory usage exceeds this % (0=disable)
  p_max_hours             IN NUMBER   DEFAULT NULL            -- Stop after N hours (NULL=unlimited)
);
```
**Time window**: Use `p_created_before_months` + `p_created_after_months` together to process one year at a time.
Example: `before=84, after=96` = baselines created between Mar 2019 and Mar 2020.

**Safety**: `p_max_fra_pct` auto-stops if archive log FRA usage or `log_archive_dest_1` exceeds threshold. `p_max_pga_pct` auto-stops if PGA Memory usage exceeds threshold. `p_max_hours` auto-stops after N hours. FIXED baselines are always excluded from ALL_OLD/ALL_STALE. Both are resumable — re-run the same command to continue where it left off.

## Usage Examples

### Reports
```sql
-- Summary report (SPM + AWR overview)
EXEC sysaux_spm_admin_pkg.report_all;

-- Detailed report (top baselines, AWR tables)
EXEC sysaux_spm_admin_pkg.report_all(NULL, 'DETAILED');
```

### SPM Only
```sql
-- Report only (no changes)
EXEC sysaux_spm_admin_pkg.run_all;

-- Drop unused baselines
EXEC sysaux_spm_admin_pkg.run_all(p_cleanup_mode => 'DROP_ONLY');

-- Drop and shrink (reclaim space)
EXEC sysaux_spm_admin_pkg.run_all(p_cleanup_mode => 'DROP_AND_SHRINK');
```

### AWR Only
```sql
-- Report AWR (no changes)
EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 6, p_mode => 'REPORT_ONLY');

-- Purge AWR snapshots older than 6 months
EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 6, p_mode => 'PURGE');
```

### SPM + AWR Combined
```sql
-- Report both (no changes)
EXEC sysaux_spm_admin_pkg.run_all(p_include_awr => 'YES');

-- Report both (keep 12 months AWR)
EXEC sysaux_spm_admin_pkg.run_all(p_include_awr => 'YES', p_awr_months_to_keep => 12);

-- Full cleanup: SPM drop/shrink + AWR purge
BEGIN
  sysaux_spm_admin_pkg.run_all(
    p_cleanup_mode       => 'DROP_AND_SHRINK',
    p_include_awr        => 'YES',
    p_awr_months_to_keep => 6,
    p_awr_mode           => 'PURGE'
  );
END;
/
```

### Bulk Cleanup (Large 500GB+ Databases)
```sql
-- Preview not-accepted baselines older than 6 months
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_target => 'NOT_ACCEPTED', p_created_before_months => 6);

-- Drop not-accepted baselines with FRA safety (stops if FRA > 85%, max 8 hours)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 6, p_max_fra_pct => 85, p_max_pga_pct => 75, p_max_hours => 8);

-- Drop never-executed baselines
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NEVER_EXECUTED', p_created_before_months => 6, p_max_fra_pct => 85, p_max_pga_pct => 75, p_max_hours => 8);

-- Shrink after all drops (off-hours)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_AND_SHRINK', p_target => 'NOT_ACCEPTED', p_created_before_months => 0);
```

### Year-by-Year Cleanup (Phased approach for 512GB+ databases)

**Option A: Automated scheduler job (recommended)**
```sql
-- Auto-detects year range from actual baseline data, skips empty years,
-- processes oldest-first with DROP_ONLY per year, then SHRINK once at the end.
-- FRA safety + max-hours per year. Re-run to resume after safety stop.
@submit_bulk_cleanup_job.sql
```
Parameters in the script: `JOB_TARGET`, `JOB_BATCH`, `JOB_FRA_PCT`, `JOB_MAX_HOURS`.

**Option B: Manual year-by-year**
```sql
-- Process one year at a time to limit archive log generation.
-- Oldest year first, verify, then proceed to next.

-- Year 2017 (108–96 months ago): preview then drop
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_target => 'NOT_ACCEPTED', p_created_before_months => 96, p_created_after_months => 108);
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 96, p_created_after_months => 108, p_max_fra_pct => 85, p_max_pga_pct => 75, p_max_hours => 8);

-- Year 2018 (96–84 months ago)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 84, p_created_after_months => 96, p_max_fra_pct => 85, p_max_pga_pct => 75, p_max_hours => 8);

-- Year 2019 (84–72 months ago)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 72, p_created_after_months => 84, p_max_fra_pct => 85, p_max_pga_pct => 75, p_max_hours => 8);

-- Year 2020 (72–60 months ago)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 60, p_created_after_months => 72, p_max_fra_pct => 85, p_max_pga_pct => 75, p_max_hours => 8);

-- Year 2021 (60–48 months ago)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 48, p_created_after_months => 60, p_max_fra_pct => 85, p_max_pga_pct => 75, p_max_hours => 8);

-- Year 2022 (48–36 months ago)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 36, p_created_after_months => 48, p_max_fra_pct => 85, p_max_pga_pct => 75, p_max_hours => 8);

-- Year 2023 (36–24 months ago)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 24, p_created_after_months => 36, p_max_fra_pct => 85, p_max_pga_pct => 75, p_max_hours => 8);

-- Year 2024 (24–12 months ago)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 12, p_created_after_months => 24, p_max_fra_pct => 85, p_max_pga_pct => 75, p_max_hours => 8);

-- Shrink ONCE after all yearly drops (off-hours)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_AND_SHRINK', p_target => 'NOT_ACCEPTED', p_created_before_months => 0);
```

### Policy Adjustment
```sql
-- Adjust SPM retention and space budget
EXEC sysaux_spm_admin_pkg.mgmt(p_mode => 'ADJUST', p_retention_weeks => 26, p_space_budget_pct => 5);
```

### AWR Policy Settings
```sql
-- Report current AWR policy (no changes)
EXEC sysaux_spm_admin_pkg.set_awr_policy;

-- Set AWR retention to 6 months (180 days)
EXEC sysaux_spm_admin_pkg.set_awr_policy(p_retention_days => 180, p_mode => 'APPLY');

-- Set retention to 3 months with 30-minute snapshot interval
EXEC sysaux_spm_admin_pkg.set_awr_policy(p_retention_days => 90, p_interval_minutes => 30, p_mode => 'APPLY');

-- Set retention to 1 year
EXEC sysaux_spm_admin_pkg.set_awr_policy(p_retention_days => 365, p_mode => 'APPLY');
```

## Logging
All reports are logged to `SYSAUX_SPM_REPORT_LOG`:
```sql
SELECT REPORT_ID, TO_CHAR(REPORT_DATE, 'YYYY-MM-DD HH24:MI') AS REPORT_DATE,
       BASELINES_BEFORE, BASELINES_AFTER, DETAIL_LEVEL
FROM SYSAUX_SPM_REPORT_LOG
ORDER BY REPORT_DATE DESC;
```

## Files
| File | Description |
|------|-------------|
| `0-setup_sysaux_spm.sql` | Main setup script (run this) |
| `create_sysaux_spm_report_log.sql` | Creates log table/sequence |
| `sysaux_spm_mgmt_pkg.sql` | Core management package |
| `sysaux_spm_admin_pkg.sql` | Admin/orchestration package |
| `submit_bulk_cleanup_job.sql` | DBMS_SCHEDULER job: auto year-by-year drop + shrink |
| `p1rds_cleanup_jobs.sql` | Per-year/quarter DBMS_SCHEDULER jobs (P1RDS plan) |
| `test_sysaux_spm_admin_pkg.sql` | Test script with examples |
| `sysaux_spm_howto.md` | How-to execution guide |
| `sysaux_spm_sample_runbook.md` | Sample production runbook |
| `DESIGN.md` | Architecture & design logic |

## Best Practices
- Always run `REPORT_ONLY` first to see what would be changed
- For 500GB+ databases, use `bulk_cleanup` with year-by-year windowing
- Use `submit_bulk_cleanup_job.sql` for automated year-by-year cleanup as a background job
- Monitor archive log generation during large drop operations
- Ensure sufficient archive log destination space (~25-60 GB per year window)
- Run `SHRINK` only once after all drops are complete, off-hours
- Test in non-production before running `PURGE` or `DROP_AND_SHRINK`
- Review log table after each run

## Troubleshooting
| Issue | Solution |
|-------|----------|
| No output | Run `SET SERVEROUTPUT ON SIZE UNLIMITED` |
| Log table missing | Run `@create_sysaux_spm_report_log.sql` |
| Package invalid | Run `@0-setup_sysaux_spm.sql` and check `SHOW ERRORS` |

---
**Author:** Oracle DBA Team  
**Version:** 1.8  
**Date:** May 2026
