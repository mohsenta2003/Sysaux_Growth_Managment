# P1RDS SYSAUX Cleanup — Action Plan

**Database:** p1rds @ dcunx217
**Toolkit:** SYSAUX SPM Admin Package v1.0
**Script:** `p1rds_cleanup_jobs.sql`
**Total Space to Reclaim:** ~312 GB
**Window:** 6-hour maintenance windows (run as many jobs as possible per window)

---

## Job Run Order

| Run  | Job Name              | Scope           | Est. Size |
|------|-----------------------|-----------------|----------:|
| 1    | P1RDS_CLN_2020_2012   | 2012–2020       |  10.79 GB |
| 2    | P1RDS_CLN_2023        | Jan–Dec 2023    |  31.97 GB |
| 3a   | P1RDS_CLN_2022_Q1     | Jan–Mar 2022    |    ~26 GB |
| 3b   | P1RDS_CLN_2022_Q2     | Apr–Jun 2022    |    ~26 GB |
| 3c   | P1RDS_CLN_2022_Q3     | Jul–Sep 2022    |    ~26 GB |
| 3d   | P1RDS_CLN_2022_Q4     | Oct–Dec 2022    |    ~26 GB |
| 4a   | P1RDS_CLN_2021_Q1     | Jan–Mar 2021    |    ~41 GB |
| 4b   | P1RDS_CLN_2021_Q2     | Apr–Jun 2021    |    ~41 GB |
| 4c   | P1RDS_CLN_2021_Q3     | Jul–Sep 2021    |    ~41 GB |
| 4d   | P1RDS_CLN_2021_Q4     | Oct–Dec 2021    |    ~41 GB |
|      |                       | **Total**       | **~312 GB** |

> **Rule:** Run one job at a time. Do NOT start the next job until the current one finishes or stops.

---

## STEP 1 — Register All 10 Jobs (Run Once Only)

```sql
-- Connect as SYSDBA first
sqlplus / as sysdba

SET SERVEROUTPUT ON SIZE UNLIMITED

-- Create all 10 jobs (DISABLED — nothing runs yet)
@p1rds_cleanup_jobs.sql
```

### Verify all 10 jobs are registered

```sql
SELECT job_name, enabled, state, comments
FROM   dba_scheduler_jobs
WHERE  job_name LIKE 'P1RDS_CLN_%'
ORDER BY job_name;
```

**Expected:** 10 rows — `ENABLED = FALSE`, `STATE = DISABLED`

---

## STEP 2 — Pre-Cleanup Baseline Snapshot (Record Before Values)

```sql
-- SYSAUX segment sizes BEFORE cleanup (save this output)
SELECT segment_name, ROUND(SUM(bytes)/1024/1024/1024, 2) AS gb
FROM   dba_segments
WHERE  tablespace_name = 'SYSAUX'
  AND  segment_name IN ('SQLOBJ$PLAN','SQLOBJ$AUXDATA','SQL$TEXT','SQLOBJ$DATA')
GROUP BY segment_name
ORDER BY gb DESC;

-- Total baseline count BEFORE cleanup (save this number)
SELECT COUNT(*) AS total_baselines
FROM   SYS.SQLOBJ$
WHERE  obj_type = 2;

-- Full health report
EXEC sysaux_spm_admin_pkg.report_all;
```

---

## STEP 3 — Start Jobs (One at a Time, In Order)

```sql
-- Run 1: 2012–2020 warmup (~10 GB) — START HERE
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2020_2012', use_current_session => FALSE);

-- Run 2: 2023 (~32 GB)
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2023',      use_current_session => FALSE);

-- Run 3a: 2022 Q1 (~26 GB)
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2022_Q1',   use_current_session => FALSE);

-- Run 3b: 2022 Q2 (~26 GB)
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2022_Q2',   use_current_session => FALSE);

-- Run 3c: 2022 Q3 (~26 GB)
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2022_Q3',   use_current_session => FALSE);

-- Run 3d: 2022 Q4 (~26 GB)
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2022_Q4',   use_current_session => FALSE);

-- Run 4a: 2021 Q1 (~41 GB)
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2021_Q1',   use_current_session => FALSE);

-- Run 4b: 2021 Q2 (~41 GB)
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2021_Q2',   use_current_session => FALSE);

-- Run 4c: 2021 Q3 (~41 GB)
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2021_Q3',   use_current_session => FALSE);

-- Run 4d: 2021 Q4 (~41 GB)
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2021_Q4',   use_current_session => FALSE);
```

---

## STEP 4 — Monitoring (Open in a Separate Session)

Run these queries throughout the maintenance window to track progress.

### Which job is running right now?

```sql
SELECT job_name, elapsed_time, cpu_used
FROM   dba_scheduler_running_jobs
WHERE  job_name LIKE 'P1RDS_CLN_%';
```

### Live progress inside the running job

```sql
SELECT module, action
FROM   v$session
WHERE  module LIKE 'P1RDS_CLN_%';
```

### FRA usage — must stay below 85%

```sql
SELECT ROUND(space_used * 100 / NULLIF(space_limit, 0), 1) AS fra_pct
FROM   v$recovery_file_dest;
```

### Archive log destination usage

```sql
SELECT dest_id, status, percent_full
FROM   v$archive_dest_status
WHERE  dest_id = 1;
```

### Plans dropped so far and % complete

```sql
SELECT report_id, report_date, bulk_target,
       plans_dropped, remaining_cnt,
       ROUND(plans_dropped / NULLIF(baselines_before,0) * 100, 1) AS pct_done,
       elapsed_hours, fra_pct, stop_reason
FROM   sysaux_spm_report_log
WHERE  report_type = 'BULK_CLEANUP' AND parent_id IS NULL
ORDER BY report_id DESC
FETCH FIRST 5 ROWS ONLY;
```

### Baseline count (watch it decrease)

```sql
SELECT COUNT(*) AS total_baselines
FROM   SYS.SQLOBJ$
WHERE  obj_type = 2;
```

### SYSAUX space (watch it shrink)

```sql
SELECT segment_name, ROUND(SUM(bytes)/1024/1024/1024, 2) AS gb
FROM   dba_segments
WHERE  tablespace_name = 'SYSAUX'
  AND  segment_name IN ('SQLOBJ$PLAN','SQLOBJ$AUXDATA','SQL$TEXT','SQLOBJ$DATA')
GROUP BY segment_name
ORDER BY gb DESC;
```

### Job history — last 10 runs

```sql
SELECT job_name, status, actual_start_date, run_duration, additional_info
FROM   dba_scheduler_job_run_details
WHERE  job_name LIKE 'P1RDS_CLN_%'
ORDER BY actual_start_date DESC
FETCH FIRST 10 ROWS ONLY;
```

**`STATUS` meanings:**

| Value       | Meaning                                          |
|-------------|--------------------------------------------------|
| `SUCCEEDED` | ✅ Job completed fully — start the next job       |
| `STOPPED`   | ✅ Hit time limit — safe, resume in next window   |
| `FAILED`    | ❌ Check `additional_info` column for error detail |

---

## STEP 5 — After Each Job: Verify Results

```sql
-- 1. Confirm job status
SELECT job_name, status, run_duration, additional_info
FROM   dba_scheduler_job_run_details
WHERE  job_name LIKE 'P1RDS_CLN_%'
ORDER BY actual_start_date DESC
FETCH FIRST 5 ROWS ONLY;

-- 2. Check stop reason (NULL = completed, MAX_HOURS = safe stop, FRA_LIMIT = check FRA)
SELECT report_id, report_date, stop_reason, fra_pct, elapsed_hours, plans_dropped
FROM   sysaux_spm_report_log
WHERE  report_type = 'BULK_CLEANUP'
ORDER BY report_id DESC
FETCH FIRST 5 ROWS ONLY;

-- 3. Space reclaimed
SELECT segment_name, ROUND(SUM(bytes)/1024/1024/1024, 2) AS gb
FROM   dba_segments
WHERE  tablespace_name = 'SYSAUX'
  AND  segment_name IN ('SQLOBJ$PLAN','SQLOBJ$AUXDATA','SQL$TEXT','SQLOBJ$DATA')
GROUP BY segment_name
ORDER BY gb DESC;

-- 4. Baseline count
SELECT COUNT(*) AS total_baselines FROM SYS.SQLOBJ$ WHERE obj_type = 2;
```

---

## STEP 6 — Stop a Job (End of Maintenance Window)

```sql
-- Replace job name with whichever job is currently running

-- Graceful stop (waits for current batch to commit — preferred)
EXEC DBMS_SCHEDULER.STOP_JOB('P1RDS_CLN_2022_Q1', force => FALSE);

-- Force stop (use only if graceful stop hangs)
EXEC DBMS_SCHEDULER.STOP_JOB('P1RDS_CLN_2022_Q1', force => TRUE);
```

> The job auto-stops at the 6-hour limit anyway. Use this only if you need to close the window early.

---

## STEP 7 — Resume in Next Maintenance Window

No changes to commands — just re-run the same EXEC for the job that was stopped.
The job picks up exactly where it left off (cursor only sees rows not yet dropped).

```sql
-- Example: resume a job that was stopped mid-run
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2022_Q1', use_current_session => FALSE);
```

---

## STEP 8 — Final Verification (After All Jobs Complete)

```sql
-- Full health report
SET SERVEROUTPUT ON SIZE UNLIMITED
EXEC sysaux_spm_admin_pkg.report_all;

-- SYSAUX occupant summary
SELECT occupant_name, ROUND(space_usage_kbytes/1024/1024, 2) AS gb
FROM   v$sysaux_occupants
ORDER BY space_usage_kbytes DESC;

-- Confirm no jobs are still running
SELECT COUNT(*) AS running_jobs
FROM   dba_scheduler_running_jobs
WHERE  job_name LIKE 'P1RDS_CLN_%';
```

**Expected:** `SQL_MANAGEMENT_BASE` size reduced significantly. `RUNNING_JOBS = 0`.

---

## Quick Reference — FRA Safety

| Condition           | What Happens                                    | Action                          |
|---------------------|-------------------------------------------------|---------------------------------|
| FRA < 85%           | Job continues normally                          | No action needed                |
| FRA >= 85%          | Job auto-stops safely (`STOP_REASON=FRA_LIMIT`) | Wait for FRA to clear, re-run   |
| archive dest1 >= 85%| Job auto-stops safely                           | Wait for logs to archive, re-run|
| 6 hours elapsed     | Job auto-stops safely (`STOP_REASON=MAX_HOURS`) | Resume in next window           |

---

*Document: P1RDS_Action_Plan.md | Toolkit: SYSAUX SPM v1.0 | Updated: 2026-04-20*
