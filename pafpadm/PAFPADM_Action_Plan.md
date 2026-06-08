# PAFPADM SYSAUX SPM Cleanup — Action Plan

**Database:** pafpadm
**Toolkit:** SYSAUX SPM Admin Package v1.0
**Scripts:** `pafpadm_cleanup_jobs.sql`, `pafpadm_window1_run.sql`
**Total Space to Reclaim:** ~510 GB (~11.5M baselines)
**Window:** 6-hour maintenance windows (Parallel Execution)

---

## Job Run Order

We have precisely chunked the data into 11 jobs to ensure maximum stability and fast processing. Each job processes ~1.0M to 1.4M rows.

| Run | Job Name | Scope | Expected Rows | Mode |
| :--- | :--- | :--- | :--- | :--- |
| 1 | `PAFPADM_CLN_2018_2021_Q1` | 2018 to Mar 2021 | ~365K | DROP_ONLY |
| 2 | `PAFPADM_CLN_2021_Q2_Q3` | Apr 2021 to Sep 2021 | ~1.15M | DROP_ONLY |
| 3 | `PAFPADM_CLN_2021_Q4_2022_Q1` | Oct 2021 to Mar 2022 | ~1.09M | DROP_ONLY |
| 4 | `PAFPADM_CLN_2022_Q2_Q3` | Apr 2022 to Sep 2022 | ~1.20M | DROP_ONLY |
| 5 | `PAFPADM_CLN_2022_Q4_2023_Q1` | Oct 2022 to Mar 2023 | ~1.34M | DROP_ONLY |
| 6 | `PAFPADM_CLN_2023_Q2` | Apr 2023 to Jun 2023 | ~974K | DROP_ONLY |
| 7 | `PAFPADM_CLN_2023_Q3_Q4` | Jul 2023 to Dec 2023 | ~1.33M | DROP_ONLY |
| 8 | `PAFPADM_CLN_2024_Q1` | Jan 2024 to Mar 2024 | ~998K | DROP_ONLY |
| 9 | `PAFPADM_CLN_2024_Q2_Q3` | Apr 2024 to Sep 2024 | ~1.10M | DROP_ONLY |
| 10 | `PAFPADM_CLN_2024_Q4_2025_Q1` | Oct 2024 to Mar 2025 | ~1.17M | DROP_ONLY |
| 11 | `PAFPADM_CLN_2025_OLDER` | Apr 2025 to Nov 2025 | ~1.43M | **DROP_AND_SHRINK** |

> [!TIP]
> The single shrink happens automatically at the end of the 11th job. This prevents the jobs from constantly fighting for locks while resizing tables.

---

## STEP 1 — Register All 11 Jobs (Run Once Only)

```sql
-- Connect as SYSDBA first
sqlplus / as sysdba

SET SERVEROUTPUT ON SIZE UNLIMITED

-- Create all 11 jobs (DISABLED — nothing runs yet)
@pafpadm_cleanup_jobs.sql
```

---

## STEP 2 — Pre-Cleanup Baseline Snapshot (Record Before Values)

```sql
-- Full health report
EXEC sysaux_spm_admin_pkg.report_all;

-- Total baseline count BEFORE cleanup (save this number)
SELECT COUNT(*) AS total_baselines
FROM   SYS.SQLOBJ$
WHERE  obj_type = 2;
```

---

## STEP 3 — Start Parallel Window 1

Since the database has the capability, we will run the first 6 jobs simultaneously.

```sql
-- Launch the first 6 jobs in parallel
@pafpadm_window1_run.sql
```

---

## STEP 4 — Monitoring (Open in a Separate Session)

Run these queries throughout the maintenance window to track progress.

### Live progress inside the running jobs
```sql
SELECT module, action
FROM   v$session
WHERE  module LIKE 'PAFPADM_CLN_%';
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
FETCH FIRST 10 ROWS ONLY;
```

### Baseline count (watch it decrease)
```sql
SELECT COUNT(*) AS total_baselines
FROM   SYS.SQLOBJ$
WHERE  obj_type = 2;
```

---

## Quick Reference — FRA Safety

| Condition | What Happens | Action |
| :--- | :--- | :--- |
| FRA < 85% | Jobs continue normally | No action needed |
| FRA >= 85% | Jobs auto-stop safely (`STOP_REASON=FRA_LIMIT`) | Wait for FRA to clear, re-run |
| 6 hours elapsed | Jobs auto-stop safely (`STOP_REASON=MAX_HOURS`) | Resume in next window |
