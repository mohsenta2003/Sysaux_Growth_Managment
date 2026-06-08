# P1RDS SYSAUX Tablespace Cleanup — Change Ticket Update
**Window 1 of ~10 | Date: 2026-04-26 | Maintenance: 01:20–06:00 CDT**

---

## Implementation Status: SUCCESSFUL — IN PROGRESS (Multi-Window)

---

## Change Summary

| Field | Value |
|---|---|
| **Database** | P1RDS |
| **Tablespace** | SYSAUX |
| **Objective** | Reclaim ~312 GB consumed by orphaned SQL Plan Baselines (SPM) |
| **Method** | Parallel DBMS_SPM.DROP_SQL_PLAN_BASELINE via DBMS_SCHEDULER jobs |
| **Window 1 Date** | 2026-04-26 01:20 – 06:00 CDT (4h 40min) |
| **Executed By** | DBA (sysdba) |
| **Change Type** | Maintenance — Resumable, non-disruptive |

---

## Implementation Approach (Deployed This Window)

### Architecture
- **Master job** (P1RDS_MASTER_CLEANUP): Orchestrates all sub-jobs in parallel, monitors contention, enforces FRA/storage safety, and auto-stops at 06:00 CDT.
- **10 sub-jobs** (P1RDS_CLN_*): Each targets a specific date range of orphaned baselines. Adaptive batch sizing (100K–500K handles/batch, ~30s target per batch).
- **Safety controls**: FRA <= 85% guard, archive dest1 health check, contention detection (auto-reduces parallelism if >= 3 sessions waiting > 10s), window hard cutoff at 06:00 CDT.

### Key Technical Decisions
- COMMIT_WRITE = BATCH,NOWAIT for redo efficiency
- PARALLEL(a,8) hint on candidate cursor — parallel scan of 106M-row SYS.SQLOBJ$
- ORA-38131 exception handler added — silently skips handles already dropped by a concurrent parallel session (race condition fix)
- Resume-safe: each run auto-skips SUCCEEDED jobs via DBA_SCHEDULER_JOB_RUN_DETAILS

---

## Window 1 Test Results

### Pre-Implementation Baseline

| Metric | Value |
|---|---|
| Total SQL Plan Baselines | ~105,542,474 |
| SYSAUX SMB Space Used | 470.35 GB |
| FRA Usage | 0% (0 / 550 GB) |
| Archive Dest1 | VALID |

### Execution Results

| Metric | Value |
|---|---|
| Window Start | 2026-04-26 01:20 CDT |
| Window End | 2026-04-26 06:00 CDT (auto-stopped by master) |
| Duration | 4 hours 40 minutes |
| Peak PX Slaves | 169 (of 640 max = 26%) |
| Sustained Drop Rate | 307,000–317,000 plans/hr per active job |
| **Plans Dropped** | **5,904,645** |
| **Baselines Remaining** | **99,637,829** |
| **SYSAUX Space Freed** | **2.18 GB** (470.35 -> 468.17 GB) |
| Archive Redo Generated | 127 GB over 6h window |
| FRA Peak | 0% throughout |
| Database Errors | None |
| Application Impact | None |

### Per-Job Results

| Job | Scope | Duration | Status | Plans Dropped |
|---|---|---|---|---|
| P1RDS_CLN_2022_Q1 | Jan–Mar 2022 | 5m 47s | SUCCEEDED | ~5,800 |
| P1RDS_CLN_2022_Q4 | Oct–Dec 2022 | 8m 49s | SUCCEEDED | ~17,600 |
| P1RDS_CLN_2021_Q1 | Jan–Mar 2021 | 1h 14m | SUCCEEDED | ~417,700 |
| P1RDS_CLN_2021_Q4 | Oct–Dec 2021 | 1h 52m | SUCCEEDED + SHRINK | ~73,500 |
| P1RDS_CLN_2020_2012 | 2012–2020 | 57m | STOPPED (contention relief) | ~200K |
| P1RDS_CLN_2021_Q3 | Jul–Sep 2021 | 42m | STOPPED (contention relief) | ~100K |
| P1RDS_CLN_2021_Q2 | Apr–Jun 2021 | 2h 16m | STOPPED (window close) | ~1.1M |
| P1RDS_CLN_2023 | Jan–Dec 2023 | 3h 30m | STOPPED (window close) | ~700K |
| P1RDS_CLN_2022_Q2 | Apr–Jun 2022 | 4h 33m | STOPPED (window close) | ~1.4M |
| P1RDS_CLN_2022_Q3 | Jul–Sep 2022 | 4h 33m | STOPPED (window close) | ~1.4M |
| P1RDS_CLN_AWR | AWR purge | — | Not started (insufficient time) | — |

Note: STOPPED jobs retain all committed drops and resume automatically in Window 2.

### Contention Management

- Started with 10 parallel jobs
- Master detected block contention on SYS.SQLOBJ$ -> auto-reduced to 8 jobs
- After reduction: Wait: none sustained for remainder of window
- No manual DBA intervention required

### Storage Safety Validation

| Check | Result |
|---|---|
| FRA never exceeded 85% threshold | PASS — Peaked at 0% |
| Archive dest1 STATUS = VALID throughout | PASS |
| No ORA-03114 / ORA-03135 connection errors | PASS |
| No ORA-1653 (tablespace full) | PASS |
| No application errors reported | PASS |

---

## Rollback Assessment

No rollback required or possible — SPM baseline drops are permanent and intentional.
All dropped baselines were orphaned (never accepted or never executed within scope dates).
Oracle optimizer will generate new plans on demand for any active SQL.

---

## Remaining Work

| Metric | Value |
|---|---|
| Plans remaining | 99,637,829 |
| Percent complete | ~5.6% |
| Estimated total windows | ~10 (4.7h each) |
| Windows completed | 1 of ~10 |
| Jobs to skip next window | 4 (already SUCCEEDED) |
| Jobs to resume next window | 6 |

### Next Window — Single Command to Execute

```sql
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_MASTER_CLEANUP', use_current_session => FALSE);
```

Master will automatically skip completed jobs and relaunch the 6 remaining.

---

## Risk Assessment — Post Window 1

| Risk | Pre-Window | Post-Window 1 |
|---|---|---|
| Archive dest1 overflow | Low | Low (127 GB/window, 1038 GB free) |
| FRA overflow | Low | Low (0% used throughout) |
| Application performance impact | Low | None observed |
| Contention causing failures | Medium | Mitigated — auto-reduction working |
| Incomplete cleanup | Accepted | Resumable across windows |

---

## Improvements Applied During This Window

1. ORA-38131 race condition — Fixed: exception handler added to DROP loop in sysaux_spm_mgmt_pkg
2. Sequential to Parallel master — Changed master job to launch all sub-jobs simultaneously
3. Fixed wall-clock cutoff — Changed from elapsed hours to hard 06:00 CDT server time stop
4. Contention auto-reduction — Master monitors V$SESSION_WAIT and sheds jobs when blocked
5. Monitoring enhanced — Added contention section [8] and batch config section [9] to p1rds_monitor.sql

---

*Generated: 2026-04-26 | Next window: next available maintenance slot*
