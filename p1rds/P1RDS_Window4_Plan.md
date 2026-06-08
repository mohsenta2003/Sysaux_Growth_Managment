# P1RDS SYSAUX Cleanup - Window 4 Plan

**Database:** P1RDS @ dcunx217
**Window:** Saturday, May 23, 2026 — 00:00 to 12:00 CDT (12 hours)
**Launch Mode:** Auto-scheduled via DBMS_SCHEDULER (no manual intervention required)
**Master Job:** `P1RDS_MASTER_CLEANUP`

---

## 1. Pre-Window Baseline (Captured 2026-05-22 14:59 CDT)

| Metric | Value |
|---|---|
| SQL Plan Baselines (total) | **82,911,057** |
| SMB Size (SQL_MANAGEMENT_BASE) | **468.17 GB** |
| AWR Size (SM/AWR) | 12.19 GB |
| AWR Snapshots | 4,327 (retention 180 days) |
| FRA Usage | 0% (0 / 550 GB) |
| Archive Dest1 | VALID |
| Archive Redo (last 6h) | 9.61 GB / 8 logs |

**Baseline log:** `/home/oracle/mohsen/v1.0/p1rds_pre_w2_baseline_20260522_1459.log`

---

## 2. Scheduled Auto-Launch

```sql
-- Master job armed via:
BEGIN
  DBMS_SCHEDULER.SET_ATTRIBUTE(
    name      => 'P1RDS_MASTER_CLEANUP',
    attribute => 'start_date',
    value     => TO_TIMESTAMP_TZ('2026-05-23 00:00:00 America/Chicago',
                                 'YYYY-MM-DD HH24:MI:SS TZR'));
  DBMS_SCHEDULER.ENABLE('P1RDS_MASTER_CLEANUP');
END;
/
```

**Verified state:** `SCHEDULED / ENABLED=TRUE / NEXT_RUN=2026-05-23 00:00:00 America/Chicago`

---

## 3. Jobs Registered (12 Total)

| Job | Role | Initial State |
|---|---|---|
| P1RDS_MASTER_CLEANUP | Orchestrator (auto-launch Sat 00:00) | SCHEDULED / ENABLED |
| P1RDS_CLN_2020_2012 | Oldest baselines | DISABLED (master enables) |
| P1RDS_CLN_2023 | 2023 baselines | DISABLED |
| P1RDS_CLN_2022_Q1..Q4 | 2022 quarterly batches | DISABLED |
| P1RDS_CLN_2021_Q1..Q4 | 2021 quarterly batches | DISABLED |
| P1RDS_CLN_AWR | AWR retention cleanup | DISABLED |

---

## 4. Runtime Behavior (Smart PGA Mode — v1.0)

- Max **3 concurrent** cleanup jobs
- **Pause** new launches when PGA > 75% or FRA > 85%
- **Resume** when both clear
- **Cutoff hour:** 12:00 CDT — no new jobs launched after cutoff
- Running jobs at cutoff complete naturally (not killed)

---

## 5. Saturday Morning Check

```sql
sqlplus / as sysdba

-- Master status
SELECT job_name, state,
       TO_CHAR(last_start_date,'YYYY-MM-DD HH24:MI:SS') AS started,
       run_count, failure_count
FROM dba_scheduler_jobs
WHERE job_name = 'P1RDS_MASTER_CLEANUP';

-- Running children
SELECT job_name, TO_CHAR(start_date,'HH24:MI:SS') started, elapsed_time
FROM dba_scheduler_running_jobs
WHERE job_name LIKE 'P1RDS%';

-- Full health
@p1rds/p1rds_monitor.sql
```

### Indicators of Healthy Run
- Master `state = RUNNING`, `last_start_date ≈ 2026-05-23 00:00`
- 2-3 child jobs visible in `dba_scheduler_running_jobs`
- Some child jobs `SUCCEEDED`, `failure_count = 0`
- FRA still well under 85%

### Red Flags
- Master `FAILED` → check `dba_scheduler_job_run_details`
- `failure_count > 0` on children → inspect error stack
- Master never launched → check DB / scheduler uptime
- SYSAUX or FRA approaching full

---

## 6. Mid-Window Monitoring (Saturday)

Run every 1-2 hours:
```sql
@p1rds/p1rds_monitor.sql
```

Emergency stop (if needed):
```sql
EXEC DBMS_SCHEDULER.STOP_JOB('P1RDS_MASTER_CLEANUP', force => TRUE);
-- Optional: also stop active children
```

---

## 7. Post-Window (Sunday)

```sql
@p1rds/p1rds_post_window2_report.sql
```

Compare against baseline log `/home/oracle/mohsen/v1.0/p1rds_pre_w2_baseline_20260522_1459.log`:

| Metric | Pre (5/22) | Post (5/24) | Delta |
|---|---|---|---|
| SQL Plan Baselines | 82,911,057 |  |  |
| SMB Size | 468.17 GB |  |  |
| FRA Usage | 0% |  |  |

---

## 8. Expectations

- **468 GB of SMB** is large — single 12-hour window will not fully clean it.
- Window 4 is one of several planned weekends.
- If jobs hit cutoff in `STOPPED` state, that is **expected**; they resume cleanly in the next window.

---

## 9. Files / Locations

| Item | Path |
|---|---|
| Source (Windows) | `c:\temp\sysaux\v1.0\` |
| Deployed (server) | `/home/oracle/mohsen/v1.0/` (P1RDS) |
| Master job script | `p1rds/p1rds_master_job.sql` |
| Cleanup jobs script | `p1rds/p1rds_cleanup_jobs.sql` |
| Baseline script | `p1rds/p1rds_pre_window2_baseline.sql` |
| Post report script | `p1rds/p1rds_post_window2_report.sql` |
| Monitor script | `p1rds/p1rds_monitor.sql` |
| Pre-baseline log (W4) | `/home/oracle/mohsen/v1.0/p1rds_pre_w2_baseline_20260522_1459.log` |
