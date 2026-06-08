**Headline:** P1RDS: SYSAUX tablespace space reclamation — SPM baseline and AWR cleanup (Phase 2) - continue previous CHG0879979 & CHG0890856

---

**Is this Change GTS driven [yes/no]:** 
Yes

**Reason for Change:**
Continuation (Window 2) of the background deletion of obsolete SQL Plan Baselines. This is a required prerequisite step before we can shrink the SYSAUX tablespace.

**Benefit of Change:**
Safely removes orphaned baseline data. This prevents future SYSAUX growth and is mandatory to eventually reclaim ~312 GB of space.

**Impact if not implemented:**
The cleanup project stalls, SYSAUX remains bloated at ~470 GB, and we risk future tablespace growth alerts and space pressure.

**Is it scheduled for defined Maintenance Window?:**
Yes. It runs strictly within the defined overnight slot (01:20 – 06:00 CDT) and automatically stops itself at the cutoff.

**How is this change being communicated:**
Updates are sent to the application team and DBA distribution list after each window completes (as done in Window 1).

---

**Execution Steps:**
Run the following single command as `SYSDBA` to resume the cleanup:
```sql
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_MASTER_CLEANUP', use_current_session => FALSE);
```
*(No manual stop is required; the job auto-stops at 06:00 CDT).*

---

**Rollback Plan:**
No rollback required. SPM baseline drops are permanent, and only obsolete/orphaned baselines are targeted.
**Contingency:** If the window needs to be aborted early, the DBA can manually run `DBMS_SCHEDULER.STOP_JOB('P1RDS_MASTER_CLEANUP', force => FALSE);` to safely pause progress.
