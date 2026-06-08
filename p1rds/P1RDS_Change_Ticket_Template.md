# P1RDS SYSAUX Master Change Ticket Template
*Use this template for all upcoming Phase 1 (Drop) windows over the next few weeks. The only thing you need to change is the "Window [X]" number.*

---

**Headline:** P1RDS: SYSAUX tablespace space reclamation — SPM baseline and AWR cleanup (Phase 2) - continue previous CHG0879979 & CHG0890856

---

**Is this Change GTS driven [yes/no]:** 
Yes

**Reason for Change:**
This is Window [ENTER WINDOW NUMBER HERE] of ~10 for the multi-phase P1RDS SYSAUX tablespace cleanup project. The primary objective is to clean up old AWR snapshots, remove unused and orphaned SQL Plan Baselines, and prepare the SYSAUX tablespace for a final shrink operation to reclaim significant space (~312 GB). This specific window continues the automated, parallel deletion of obsolete baselines from the data dictionary.

**Benefit of Change:**
- Frees up large amounts of SYSAUX data dictionary space.
- Prevents future abnormal SYSAUX growth.
- Improves stability of SYS and WRH$ segment usage.
- Ensures AWR and SPM data retention aligns with current internal standards.
- Reduces risk of SYSAUX-related performance issues and monitoring failures.

**Risk and impact analysis:**
- **If not implemented:** Continued high SYSAUX usage (~470 GB), high risk of tablespace growth alerts, severe space pressure, and degraded performance of AWR/SPM components. The space reclamation project will stall.
- **Execution Risks:** The cleanup process generates archive redo logs and uses FRA space. This is heavily mitigated by the `P1RDS_MASTER_CLEANUP` automation, which actively monitors block contention, enforces a strict 85% FRA safety limit, and auto-reduces or stops jobs if wait times exceed safety thresholds. Application impact is zero.

**Is it scheduled for defined Maintenance Window?:**
Yes. This cleanup is required to run within the defined maintenance window (01:20 – 06:00 CDT) to ensure zero application impact. The custom automation framework enforces a hard auto-stop at the end of the window.

**How is this change being communicated:**
Communication will be sent to the application team and DBA distribution list after each window completes. Change details and lessons learned will also be documented in the KB after the entire multi-window Phase 1 is complete.

---

**Implementation plan:**
Run the following single command as `SYSDBA` to resume the cleanup:
```sql
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_MASTER_CLEANUP', use_current_session => FALSE);
```
*(No manual stop is required; the master job automatically launches remaining sub-jobs and stops them gracefully at 06:00 CDT).*

**Test plan:**
- Verify `P1RDS_MASTER_CLEANUP` successfully launched the sub-jobs by checking `dba_scheduler_running_jobs`.
- Monitor the database alert log and `v$session` for any ORA errors or sustained blocked sessions.
- Run the provided health check script (`@p1rds_monitor.sql`) during execution to confirm FRA remains below 85% and the baseline drop count is incrementing successfully.
- Post-window, query `dba_scheduler_job_run_details` to verify all executed jobs ended with status `SUCCEEDED` or `STOPPED` (graceful cutoff).
- Verify the total baseline count in `SYS.SQLOBJ$` has decreased compared to pre-window levels.

---

**Backout plan:**
No backout/rollback required. SPM baseline drops are permanent, and only obsolete/orphaned baselines are targeted. The optimizer will parse new plans dynamically if required by active application SQL.

**Contingency / Emergency Stop:**
If the window needs to be aborted early, the DBA can safely pause progress without data corruption or rollback segment overhead by running:
```sql
EXEC DBMS_SCHEDULER.STOP_JOB('P1RDS_MASTER_CLEANUP', force => FALSE);
```
