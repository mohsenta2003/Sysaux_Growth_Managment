# P1RDS SYSAUX Tablespace Cleanup — Change Ticket (Window 2)

---

## Change Summary

| Field | Value |
|---|---|
| **Database** | P1RDS |
| **Tablespace** | SYSAUX |
| **Objective** | Window 2 of ~10: Resume parallel deletion of orphaned SQL Plan Baselines (SPM) to reclaim space |
| **Method** | Resuming `P1RDS_MASTER_CLEANUP` via DBMS_SCHEDULER |
| **Executed By** | DBA (sysdba) |
| **Change Type** | Maintenance — Resumable, non-disruptive |
| **Estimated Duration** | 4.7 hours (auto-stops at 06:00 CDT) |

---

## Review of Previous Steps (Window 1)

**Execution Date:** 2026-04-26 01:20 – 06:00 CDT
**Status:** SUCCESSFUL — Stopped Gracefully at 6 AM Cutoff

- The new parallel framework was deployed using a master orchestration job.
- **Results:** Dropped ~5.9M baselines, freeing 2.18 GB of data dictionary space so far.
- **Safety:** Storage (FRA and Archive Logs) remained fully healthy (FRA peaked at 0%). Automated contention management correctly shed jobs to prevent block waiting. No application impact.
- **Jobs Completed:** 4 jobs finished entirely (2022 Q1, 2022 Q4, 2021 Q1, 2021 Q4).
- **Jobs Pending:** 6 jobs hit the 6 AM hard cutoff or were paused for contention relief and will resume in Window 2 exactly where they left off.

---

## Execution Steps for This Change (Window 2)

Because the orchestration framework handles parallel job dispatch, contention monitoring, and time tracking, starting Window 2 requires only a single step. 

### Pre-Checks (Optional but Recommended)
Verify FRA is healthy and Archive destination has sufficient space before starting.

### Step 1: Execute Master Cleanup Job
Run the following single command as `SYSDBA`:

```sql
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_MASTER_CLEANUP', use_current_session => FALSE);
```

*Note: The master job will automatically detect that 4 sub-jobs are already SUCCEEDED and will skip them. It will only launch the 6 remaining incomplete sub-jobs.*

### Step 2: Monitoring (Optional)
You can track live execution status and throughput using the monitoring script provided in the package:
```sql
@p1rds_monitor.sql
```

### Step 3: Job Stop (Automated)
No manual stop is required. The master job will automatically issue graceful stop commands to all running sub-jobs at **06:00 CDT**, wait for them to wrap up their current batch, and then exit.

---

## Rollback / Contingency Plan

- **Rollback:** No rollback required. SPM baseline drops are intentional and permanent. All targeted baselines are obsolete/orphaned. The optimizer will simply parse new plans for any active SQL.
- **Emergency Stop:** If the DBA needs to abort the window prematurely, they can manually stop the master job or any sub-job using standard `DBMS_SCHEDULER.STOP_JOB` commands. The framework will retain all progress up to that point.
