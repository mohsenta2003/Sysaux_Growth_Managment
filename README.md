# SYSAUX Space Management Toolkit

[![Oracle](https://img.shields.io/badge/Oracle-19c%2B-red?logo=oracle)](https://www.oracle.com/database/)
[![PL/SQL](https://img.shields.io/badge/PL%2FSQL-Package-blue)](https://docs.oracle.com/en/database/)
[![License](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![Version](https://img.shields.io/badge/Version-1.7-brightgreen)](CHANGELOG.md)

> **Enterprise-grade PL/SQL toolkit for Oracle SYSAUX tablespace management** — Automate SQL Plan Baseline cleanup and AWR snapshot purging with space reclamation.

---

## 🎯 Problem Statement

Oracle's SYSAUX tablespace grows continuously due to:
- **SQL Plan Management (SPM)** accumulating unused/obsolete baselines
- **AWR (Automatic Workload Repository)** storing historical snapshots indefinitely
- No built-in "shrink" capability after cleanup

**This toolkit solves it** by providing automated reporting, cleanup, and space reclamation in a single, reusable package.

---

## ✨ Features

| Feature | Description |
|---------|-------------|
| 📊 **Unified Reporting** | Single command to view SPM baselines + AWR snapshots + space usage |
| 🧹 **SPM Cleanup** | Drop unused/never-executed baselines with configurable filters |
| 📦 **AWR Purge** | Remove old AWR snapshots with retention control (1-12 months) |
| ⏱️ **AWR Policy** | Set AWR retention period (days) and snapshot interval (minutes) |
| 💾 **Space Reclamation** | SHRINK SPACE CASCADE on SMB and WRH$ tables to actually free disk |
| 📝 **Audit Logging** | All operations logged to `SYSAUX_SPM_REPORT_LOG` table |
| 🔒 **Safe Mode** | `REPORT_ONLY` mode previews changes before execution |
| ⚙️ **Policy Management** | Adjust retention weeks, space budget, capture filters |
| 🚀 **Bulk Collect** | BULK COLLECT with configurable batches (default 5000) + PARALLEL(8) scans |
| 🛡️ **Dual Disk Safety** | Auto-stop on FRA usage OR `log_archive_dest_1` filling up |
| 📅 **Per-Year/Quarter Jobs** | Pre-built DBMS_SCHEDULER jobs per year with quarterly splits |
| ⚡ **Session Tuning** | COMMIT WRITE BATCH NOWAIT, direct path reads, forced parallel |
| 🔐 **FIXED Protection** | FIXED baselines always excluded from ALL_OLD / ALL_STALE drops |
| 🤖 **Master Parallel Job** | Single job launches ALL cleanup jobs simultaneously, monitors contention, auto-resumes across windows |
| 🪟 **Wall-Clock Window Aware** | Hard cutoff at 06:00 server time; auto-stops + gracefully drains all running jobs |
| 💡 **Drop-First Strategy** | Jobs 1–9 use DROP_ONLY; single DROP_AND_SHRINK at the very end for efficiency |
| 🔀 **Contention Auto-Reduction** | Master monitors V$SESSION_WAIT; sheds parallel jobs if >= 3 sessions blocked >10s |
| 🛡️ **ORA-38131 Safe** | Parallel DROP race condition handled — concurrent drops silently skipped, no job crash |

---

## 📋 Prerequisites

- Oracle Database **19c** or higher
- **SYS** or **SYSDBA** privileges
- `SERVEROUTPUT` enabled for console output

---

## 🚀 Quick Start

### 1. Clone the Repository
```bash
git clone https://github.com/your-org/sysaux-toolkit.git
cd sysaux-toolkit
```

### 2. Deploy to Database
```sql
-- Connect as SYS
sqlplus / as sysdba

-- Run setup script
@0-setup_sysaux_spm.sql
```

### 3. Run Your First Report
```sql
SET SERVEROUTPUT ON SIZE UNLIMITED
EXEC sysaux_spm_admin_pkg.report_all;
```

---

## 📖 Usage

### Health Check (Safe - No Changes)
```sql
-- Summary report
EXEC sysaux_spm_admin_pkg.report_all;

-- Detailed report with top objects
EXEC sysaux_spm_admin_pkg.report_all(NULL, 'DETAILED');
```

### SPM Baseline Cleanup
```sql
-- Preview what will be dropped
EXEC sysaux_spm_admin_pkg.run_all;

-- Drop unused baselines
EXEC sysaux_spm_admin_pkg.run_all(p_cleanup_mode => 'DROP_ONLY');

-- Drop + shrink to reclaim space
EXEC sysaux_spm_admin_pkg.run_all(p_cleanup_mode => 'DROP_AND_SHRINK');
```

### AWR Snapshot Cleanup
```sql
-- Preview (keep 6 months)
EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 6, p_mode => 'REPORT_ONLY');

-- Purge + shrink
EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 6, p_mode => 'PURGE_AND_SHRINK');
```

### AWR Policy Settings
```sql
-- Report current AWR policy (no changes)
EXEC sysaux_spm_admin_pkg.set_awr_policy;

-- Set AWR retention to 6 months (180 days)
EXEC sysaux_spm_admin_pkg.set_awr_policy(p_retention_days => 180, p_mode => 'APPLY');

-- Set retention to 3 months with 30-minute snapshot interval
EXEC sysaux_spm_admin_pkg.set_awr_policy(p_retention_days => 90, p_interval_minutes => 30, p_mode => 'APPLY');
```

### Bulk Cleanup (Large 500GB+ Databases)
```sql
// Step 1: Preview not-accepted baselines older than 6 months
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_target => 'NOT_ACCEPTED', p_created_before_months => 6);

// Step 2: Drop not-accepted baselines with FRA and PGA safety
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 6, p_max_fra_pct => 85, p_max_pga_pct => 75, p_max_hours => 8);

// Step 3: Drop never-executed baselines older than 6 months
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NEVER_EXECUTED', p_created_before_months => 6, p_max_fra_pct => 85, p_max_pga_pct => 75, p_max_hours => 8);

// Step 4: Nuclear option — drop ALL old baselines (including accepted) except fixed
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'ALL_OLD', p_created_before_months => 6, p_max_fra_pct => 85, p_max_pga_pct => 75, p_max_hours => 8);

// Step 5: Shrink after all drops (off-hours)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_AND_SHRINK', p_target => 'NOT_ACCEPTED', p_created_before_months => 0);
```

**Safety parameters:**
- `p_max_fra_pct => 85` — auto-stop if FRA usage OR `log_archive_dest_1` exceeds 85%
- `p_max_pga_pct => 75` — auto-stop if PGA Memory usage exceeds 75%
- `p_max_hours => 8` — auto-stop after 8 hours (time-box each run)
- FIXED baselines are always protected (never dropped by ALL_OLD / ALL_STALE)
- Both are safe to use: re-run the same command to resume where it left off.

### Year-by-Year Cleanup (512GB+ databases)

**Option A: Automated scheduler job (recommended)**
```sql
-- Submits a DBMS_SCHEDULER job that auto-detects years from actual data,
-- skips empty years, drops year-by-year, then shrinks once at the end.
-- FRA safety + max-hours apply to each year. Re-run to resume after safety stop.
@submit_bulk_cleanup_job.sql
```

**Option C: Per-year/quarter scheduler jobs with master sequencing (P1RDS-style, recommended for 500GB+)**

This is the most efficient approach for large databases with limited maintenance windows.
It uses a **drop-first strategy**: jobs 1–9 use `DROP_ONLY`, and only the final job does `DROP_AND_SHRINK`.
This avoids redundant shrink operations and maximises throughput within each window.

```sql
-- Step 1: Register all 11 cleanup jobs (created DISABLED)
@p1rds_cleanup_jobs.sql

-- Step 2: Register the master sequencing job
@p1rds_master_job.sql

-- Step 3: Each maintenance window — just one command
-- Master job runs all jobs in order, stops at 6h, auto-resumes next window
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_MASTER_CLEANUP', use_current_session => FALSE);

-- Monitor master job progress
SELECT job_name, elapsed_time FROM dba_scheduler_running_jobs WHERE job_name = 'P1RDS_MASTER_CLEANUP';
SELECT module, action FROM v$session WHERE module = 'P1RDS_MASTER_CLEANUP';

-- Or run individual jobs manually (without master job)
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2020_2012', use_current_session => FALSE);
```

**P1RDS Job Schedule:**

| Run | Job Name | Scope | Est. Size | Mode |
|-----|----------|-------|----------:|------|
| 1 | `P1RDS_CLN_2020_2012` | 2012–2020 | 10.79 GB | DROP_ONLY |
| 2 | `P1RDS_CLN_2023` | Jan–Dec 2023 | 31.97 GB | DROP_ONLY |
| 3a | `P1RDS_CLN_2022_Q1` | Jan–Mar 2022 | ~26 GB | DROP_ONLY |
| 3b | `P1RDS_CLN_2022_Q2` | Apr–Jun 2022 | ~26 GB | DROP_ONLY |
| 3c | `P1RDS_CLN_2022_Q3` | Jul–Sep 2022 | ~26 GB | DROP_ONLY |
| 3d | `P1RDS_CLN_2022_Q4` | Oct–Dec 2022 | ~26 GB | DROP_ONLY |
| 4a | `P1RDS_CLN_2021_Q1` | Jan–Mar 2021 | ~41 GB | DROP_ONLY |
| 4b | `P1RDS_CLN_2021_Q2` | Apr–Jun 2021 | ~41 GB | DROP_ONLY |
| 4c | `P1RDS_CLN_2021_Q3` | Jul–Sep 2021 | ~41 GB | DROP_ONLY |
| 4d | `P1RDS_CLN_2021_Q4` | Oct–Dec 2021 | ~41 GB | **DROP_AND_SHRINK** |
| 5 | `P1RDS_CLN_AWR` | AWR > 6 months | TBD | PURGE_AND_SHRINK |
| | | **Total** | **~312 GB** | |

**Master Job Features (v1.7+):**
- Launches ALL eligible jobs **simultaneously** (parallel mode, max 3 jobs at a time)
- Hard wall-clock cutoff at **06:00 server time** (CDT) — not elapsed hours
- Checks FRA and `log_archive_dest_1` before launch and every poll cycle (stops at 85%)
- **Smart PGA Orchestrator**: actively polls `V$PGASTAT`. Delays launching jobs if PGA > 75%, and instantly kills youngest job if PGA > 90% to prevent `ORA-04036` instance crash.
- **Contention detection**: monitors V$SESSION_WAIT every 30s; stops youngest job if >= 3 sessions blocked >10s
- Skips already-SUCCEEDED jobs on resume — re-run master to continue across windows
- Runs AWR cleanup last if time allows
- Logs progress with timestamps via `DBMS_OUTPUT` and `DBMS_APPLICATION_INFO`

**Option B: Manual year-by-year from SQL*Plus**
```sql
-- Process one year at a time to control archive log generation.
-- Each year generates ~25-60 GB of archive logs instead of 200-500 GB at once.

-- Year 2017 (108-96 months ago)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 96, p_created_after_months => 108, p_max_fra_pct => 85, p_max_pga_pct => 75, p_max_hours => 8);

-- Year 2018 (96-84 months ago)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 84, p_created_after_months => 96, p_max_fra_pct => 85, p_max_pga_pct => 75, p_max_hours => 8);

-- Year 2019 (84-72) ... Year 2020 (72-60) ... etc.

-- Shrink ONCE after all yearly drops (off-hours)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_AND_SHRINK', p_target => 'NOT_ACCEPTED', p_created_before_months => 0);
```

### Full Cleanup (SPM + AWR)
```sql
BEGIN
  sysaux_spm_admin_pkg.run_all(
    p_cleanup_mode       => 'DROP_AND_SHRINK',
    p_include_awr        => 'YES',
    p_awr_months_to_keep => 6,
    p_awr_mode           => 'PURGE_AND_SHRINK'
  );
END;
/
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

---

## 🏗️ Architecture

```
┌─────────────────────────────────────────────────────────┐
│              sysaux_spm_admin_pkg (User API)            │
│  ┌────────────┐ ┌──────────────┐ ┌────────────────┐     │
│  │ report_all │ │   run_all    │ │handle_awr_data │     │
│  │bulk_cleanup│ │ mgmt/cleanup │ │ set_awr_policy │     │
│  └─────┬──────┘ └──────┬───────┘ └───────┬────────┘     │
└────────┼───────────────┼─────────────────┼──────────────┘
         │               │                 │
         ▼               ▼                 ▼
┌─────────────────────────────────────────────────────────┐
│           sysaux_spm_mgmt_pkg (Core Logic)              │
│  ┌──────────────┐  ┌─────────┐  ┌─────────┐            │
│  │ bulk_cleanup │  │ cleanup │  │  mgmnt  │            │
│  └──────┬───────┘  └────┬────┘  └────┬────┘            │
└─────────┼───────────────┼────────────┼──────────────────┘
               │                   │
               ▼                   ▼
┌─────────────────────────────────────────────────────────┐
│    DBMS_SPM    │    DBMS_WORKLOAD_REPOSITORY           │
└─────────────────────────────────────────────────────────┘
               │                   │
               ▼                   ▼
┌─────────────────────────────────────────────────────────┐
┌─────────────────────────────────────────────────────────┐
│  SMB Tables (SQL$, SQLOBJ$)  │  AWR Tables (WRH$_*)    │
│                    SYSAUX TABLESPACE                    │
└─────────────────────────────────────────────────────────┘
```

---

### 🏭 Large Database Architecture (500 GB+ / P1RDS-Style)

For databases with hundreds of millions of SQL Plan Baselines, a single-session sequential cleanup is impractical within a maintenance window. The toolkit provides a **parallel orchestration layer** built on `DBMS_SCHEDULER` that maximises throughput while maintaining full safety.

```
  Maintenance Window  01:20 ──────────────────────────── 06:00 CDT
                            │                                 │
                            ▼                                 │ (hard cutoff)
              ┌─────────────────────────┐                     │
              │   P1RDS_MASTER_CLEANUP  │  polls every 30s    │
              │   (Orchestrator Job)    │ ────────────────────►│
              │                         │                     │
              │  ✔ FRA / dest1 check    │                     │
              │  ✔ Contention monitor   │                     │
              │  ✔ Window clock check   │                     │
              └────────────┬────────────┘                     │
                           │ launches ALL simultaneously      │
          ┌────────────────┼────────────────┐                 │
          ▼                ▼                ▼                 │
  ┌──────────────┐ ┌──────────────┐ ┌──────────────┐          │
  │P1RDS_CLN_    │ │P1RDS_CLN_    │ │P1RDS_CLN_    │   ...    │
  │2020_2012     │ │2022_Q2       │ │2022_Q3       │ (10 jobs)│
  │DROP_ONLY     │ │DROP_ONLY     │ │DROP_ONLY     │         │
  └──────┬───────┘ └──────┬───────┘ └──────┬───────┘         │
         │                │                │                  │
         ▼                ▼                ▼                  │
  ┌────────────────────────────────────────────────────────┐  │
  │           bulk_cleanup() — per job session             │  │
  │                                                        │  │
  │  CURSOR (PARALLEL 8 hint) → SYS.SQLOBJ$ base tables    │  │
  │  BULK COLLECT LIMIT 100K → DBMS_SPM.DROP_SQL_PLAN_     │  │
  │  BASELINE → COMMIT WRITE BATCH NOWAIT → log batch      │  │
  │                                                        │  │
  │  ORA-38131 caught → skip (concurrent drop, safe)       │  │
  │  Adaptive batch: shrink if slow, grow if fast          │  │
  └────────────────────────────────────────────────────────┘  │
         │                                                     │
         ▼                                                     │
  ┌────────────────────────────────────────────────────────┐  │
  │         SYSAUX_SPM_REPORT_LOG (Audit Table)            │  │
  │  BULK_CLEANUP row  →  BULK_PROGRESS rows per batch     │  │
  └────────────────────────────────────────────────────────┘  │
                                                              │
              ◄────────── 06:00 stop all jobs ───────────────►│
              (graceful: STOP_JOB → committed work preserved)
```

#### Key Techniques for Large Databases

| Technique | Detail | Benefit |
|---|---|---|
| **Parallel job launch** | All 10 jobs start simultaneously via master | 6–8x throughput vs sequential |
| **PARALLEL(a,8) cursor hint** | Each job scans SYS.SQLOBJ$ with 8 PX slaves | Fast candidate scan on 100M+ row table |
| **BULK COLLECT 100K** | Fetches 100,000 handles per batch | Minimises parse overhead vs row-by-row |
| **COMMIT WRITE BATCH NOWAIT** | Async redo commit | Reduces redo I/O wait per batch |
| **Adaptive batch sizing** | Shrinks batch if >180s, grows if <30s | Keeps each batch within safe time window |
| **ORA-38131 handler** | Catches "handle already dropped" from concurrent sessions | Prevents job crash during parallel execution |
| **Contention auto-reduction** | Master polls V$SESSION_WAIT every 30s; stops youngest job if ≥3 blocked >10s | Eliminates TX/buffer lock cascades |
| **Wall-clock cutoff** | Master checks server time vs 06:00, not elapsed counter | Predictable stop regardless of start delay |
| **Resume-safe design** | already_done() skips SUCCEEDED jobs on re-run | No re-work across maintenance windows |
| **Drop-first strategy** | All jobs use DROP_ONLY except last (DROP_AND_SHRINK) | Avoids redundant mid-run shrinks |
| **SYS base tables** | Queries SYS.SQLOBJ$, SYS.SQL$TEXT directly (not DBA_ views) | Avoids view overhead and TEMP exhaustion |
| **Session tuning** | PARALLEL_FORCE_LOCAL, direct path reads, recyclebin off, DDL_LOCK_TIMEOUT | Maximises throughput per session |
| **FRA + dest1 guard** | Checked at master launch and per poll cycle | Auto-stops before archive dest fills |

---

## 📁 File Structure

```
sysaux-toolkit/
├── 0-setup_sysaux_spm.sql                   # Main setup script (run this first)
├── create_sysaux_spm_report_log.sql          # Audit log table DDL
├── sysaux_spm_mgmt_pkg.sql                   # Core logic package (bulk_cleanup, shrink, AWR)
│                                             #   v1.7+: ORA-38131 handler, adaptive batching
├── sysaux_spm_admin_pkg.sql                  # User-facing API package
├── submit_bulk_cleanup_job.sql               # Auto year-by-year scheduler job (generic)
│
├── p1rds_cleanup_jobs.sql                    # P1RDS: 10 per-year/quarter jobs
│                                             #   DROP_ONLY (jobs 1-9) + DROP_AND_SHRINK (final)
│                                             #   batch_size=100K, max_batch=500K
├── p1rds_master_job.sql                      # P1RDS: parallel master orchestration job
│                                             #   Launches all jobs simultaneously
│                                             #   Hard 06:00 CDT wall-clock cutoff
│                                             #   Contention detection + auto-reduction
│                                             #   FRA + dest1 safety, auto-resume across windows
├── p1rds_monitor.sql                         # SQL*Plus / Toad monitoring dashboard
│                                             #   [1] Running jobs  [2] Current run
│                                             #   [3] Batch progress  [4] Live sessions
│                                             #   [5] Storage health  [6] Baseline count
│                                             #   [7] Scheduler history
│                                             #   [8] Contention check (per-job + system-wide)
│                                             #   [9] Batch config verification
├── p1rds_watch.sh                            # AIX/ksh live monitor (auto-refreshes 30s/300s)
│                                             #   Jobs, batches, FRA, contention — no heavy queries
│
├── P1RDS_Action_Plan.md                      # Step-by-step DBA execution guide
├── P1RDS_Change_Ticket_Update.md             # Window 1 change ticket update
├── P1RDS_Post_Implementation_Testing.md      # Window 1 post-implementation test results
├── P1RDS_Window1_Email.md                    # Window 1 team communication email
│
├── test_sysaux_spm_admin_pkg.sql             # Test script & examples
├── sysaux_spm_howto.md                       # How-to execution guide
├── sysaux_spm_sample_runbook.md              # Sample production runbook
├── DESIGN.md                                 # Architecture & design logic
├── README.md                                 # This file
└── README_pkg.md                             # Detailed package API documentation
```

---

## ⚙️ Configuration Options

### SPM Cleanup Modes
| Mode | Action |
|------|--------|
| `REPORT_ONLY` | Preview only (default, safe) |
| `DROP_ONLY` | Drop unused baselines |
| `DROP_AND_SHRINK` | Drop + shrink tables |

### Bulk Cleanup Targets
| Target | What Gets Dropped | Risk |
|--------|-------------------|------|
| `NOT_ACCEPTED` | Baselines never evolved/accepted (default, safest) | Low |
| `NEVER_EXECUTED` | Baselines that have never been used by optimizer | Medium |
| `ALL_STALE` | Baselines not created or executed within cutoff, not fixed | Higher — review report first |
| `ALL_OLD` | ALL baselines older than cutoff, excluding FIXED (including accepted/enabled) | Highest — drops working plans |

### AWR Modes
| Mode | Action |
|------|--------|
| `REPORT_ONLY` | Preview only (default, safe) |
| `PURGE` | Delete old snapshots |
| `PURGE_AND_SHRINK` | Delete + shrink WRH$ tables |

### AWR Policy Modes (set_awr_policy)
| Mode | Action |
|------|--------|
| `REPORT_ONLY` | Show current policy (default, safe) |
| `APPLY` | Apply new retention/interval settings |

### Retention Settings
| Parameter | Default | Description |
|-----------|---------|-------------|
| `p_retention_weeks` | 26 | SPM baseline retention (weeks) |
| `p_awr_months_to_keep` | 6 | AWR snapshot retention for purge (months) |
| `p_retention_days` | 180 | AWR policy retention (days): 30=1mo, 90=3mo, 180=6mo, 365=1yr |
| `p_interval_minutes` | NULL | AWR snapshot interval (minutes, min 10, NULL=keep current) |
| `p_space_budget_pct` | 10 | Max % of SYSAUX for SPM |

---

## 📊 Sample Output

```
============================================================
==== SYSAUX SPM ADMIN: REPORT ALL ====
============================================================
Detail Level: SUMMARY

==== SYSAUX TABLESPACE OVERVIEW ====
Total SYSAUX Size: 2.45 GB

==== SPACE BY OCCUPANT ====
SQL_MANAGEMENT_BASE          : 0.85 GB
SM/AWR                       : 1.12 GB
SM/OPTSTAT                   : 0.28 GB

==== SPM BASELINE SUMMARY ====
Total Baselines: 1,247
Never Executed: 892
Older than 1 Year: 456

==== AWR SUMMARY ====
Total Snapshots: 2,890
Snapshots older than 6 months: 1,445
WRH$ Tables Size: 0.98 GB
```

---

## 🤝 Contributing

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/new-feature`)
3. Commit changes (`git commit -m 'Add new feature'`)
4. Push to branch (`git push origin feature/new-feature`)
5. Open a Pull Request

---

## 📄 License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

---

## 🙏 Acknowledgments

- Oracle Documentation for DBMS_SPM and DBMS_WORKLOAD_REPOSITORY
- Oracle DBA community for best practices

---

## 📧 Support

For issues and feature requests, please [open an issue](https://github.com/your-org/sysaux-toolkit/issues).

---

## 📋 Version History

| Version | Key Changes |
|---------|-------------|
| 1.0 | Initial: `report_all`, `cleanup`, `run_all` |
| 1.1 | Added AWR cleanup, `set_awr_policy`, audit logging |
| 1.4 | Fixed TEMP exhaustion (SQLOBJ$ base tables), `bulk_cleanup`, FRA safety auto-stop, max-hours limit, auto-detect year range scheduler job, improved shrink |
| 1.6 | BULK COLLECT batching, all queries on SYS base tables with PARALLEL(8), FIXED baseline protection, `log_archive_dest_1` safety check, `COMMIT WRITE BATCH NOWAIT`, session tuning (forced parallel, direct path reads, recyclebin off, DDL_LOCK_TIMEOUT), per-year/quarter scheduler jobs (`p1rds_cleanup_jobs.sql`) |
| **1.6 P1RDS** | Drop-first strategy (DROP_ONLY jobs 1–9, single DROP_AND_SHRINK at end), `p_batch_size` increased to 5000, `p_max_hours` set to 6 for maintenance window compliance, AWR job added (`P1RDS_CLN_AWR`), master sequencing job (`p1rds_master_job.sql`) with 6h timer, FRA + dest1 pre-checks, auto-resume across windows, DBA action plan (`P1RDS_Action_Plan.md`) |
| **1.7 P1RDS** | **Parallel master job** — launches all sub-jobs simultaneously (was sequential); **hard wall-clock cutoff** at 06:00 server time (was elapsed hours); **contention auto-reduction** — master monitors V$SESSION_WAIT, stops youngest job when >= 3 sessions blocked; **ORA-38131 race condition fix** — parallel DROP of same handle silently skipped; batch size raised to 100K/500K; **AIX monitor** (`p1rds_watch.sh`) with 30s/300s refresh and contention line; **enhanced SQL monitor** (`p1rds_monitor.sql`) with contention [8] and batch config [9] sections; Window 1 execution docs added |
| **1.8 P1RDS** | **Smart PGA Orchestrator** — limits to 3 concurrent jobs, delays launch if PGA > 75%, emergency brake if PGA > 90%; internal `p_max_pga_pct` package threshold; monitoring scripts enhanced with live PGA memory display. |

---

**⭐ Star this repo if it helped you manage your SYSAUX tablespace!**
