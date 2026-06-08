# Weekend SYSAUX Cleanup Execution Plan

**Date:** Weekend of May 22-24, 2026  
**Databases:** P1RDS and PAFPADM  
**Version:** v1.0 (Smart PGA Orchestration)  
**Maintenance Window:** Saturday 00:00 - Sunday 06:00

---

## 📋 Pre-Weekend Checklist

### ✅ Version Verification
Your current code in `v1.0` directory **already includes v1.0 features**:
- ✅ Smart PGA Threshold (75% limit) with auto-pause
- ✅ "Sleep and Start" Pipeline with Master Orchestrator
- ✅ Traditional Storage Support (FRA + log_archive_dest_1)
- ✅ PAFPADM Synchronization complete

**No code migration needed** - your working directory contains the latest features despite being named "v1.0".

### ✅ Pre-Execution Tasks

#### Friday Before the Weekend:

1. **🔄 Recreate Packages (CRITICAL - Do First!)**
   
   Deploy v1.0 packages to **both databases** to ensure PGA protection is active:
   
   ```sql
   -- === P1RDS ===
   sqlplus / as sysdba
   SET SERVEROUTPUT ON SIZE UNLIMITED
   
   -- Recreate packages (automatically backs up and restores log history)
   @0-setup_sysaux_spm.sql
   
   -- Verify packages compiled successfully
   SELECT object_name, object_type, status
   FROM dba_objects
   WHERE object_name LIKE 'SYSAUX_SPM%'
   ORDER BY object_name;
   -- All should show STATUS = 'VALID'
   
   -- Verify v1.0 PGA feature exists
   SELECT COUNT(*) AS has_pga_protection
   FROM dba_source
   WHERE name = 'SYSAUX_SPM_MGMT_PKG'
     AND TYPE = 'PACKAGE'
     AND LOWER(text) LIKE '%p_max_pga_pct%';
   -- Should return > 0
   
   -- Verify log data preserved (if there was previous data)
   SELECT COUNT(*) AS total_logs,
          MIN(report_date) AS oldest_log,
          MAX(report_date) AS newest_log
   FROM SYSAUX_SPM_REPORT_LOG;
   ```
   
   ```sql
   -- === PAFPADM ===
   sqlplus / as sysdba
   SET SERVEROUTPUT ON SIZE UNLIMITED
   
   -- Recreate packages (automatically backs up and restores log history)
   @0-setup_sysaux_spm.sql
   
   -- Run same verification queries as P1RDS above
   ```
   
   **What this deploys:**
   - `sysaux_spm_admin_pkg` - Main user interface with all procedures
   - `sysaux_spm_mgmt_pkg` - Core logic with **p_max_pga_pct** PGA protection
   - `sysaux_spm_report_log` table - Audit/progress logging (**history auto-preserved**)
   
   **Automatic Log History Preservation:**
   - ✅ Script checks if log table exists
   - ✅ Backs up existing data automatically
   - ✅ Creates new table with v1.0 structure
   - ✅ Restores historical data (v1.0 is backward compatible)
   - ✅ Cleans up backup table after successful restore
   - ✅ If restore fails, backup table preserved for manual recovery
   - ✅ If no previous logs exist, starts fresh
   
   **You'll see output like:**
   ```
   ✓ Backed up 47 log records
   ✓ Dropped existing log table
   ✓ Log table and sequence created successfully
   ✓ Restored 47 historical log records
   ✓ Cleaned up backup table
   ```
   
   ⚠️ **Do not skip this step!** Without v1.0 packages, PGA protection won't work.

2. **Backup Verification**
   ```sql
   -- Verify recent backups exist
   SELECT MAX(completion_time) AS last_backup
   FROM v$backup_set
   WHERE backup_type = 'D';
   ```

3. **Baseline Snapshot** (Both Databases)
   ```sql
   -- Save these outputs to files
   @p1rds/p1rds_pre_window2_baseline.sql    -- For P1RDS
   -- or manually run for PAFPADM:
   
   SELECT COUNT(*) AS total_baselines FROM SYS.SQLOBJ$ WHERE obj_type = 2;
   
   SELECT segment_name, ROUND(SUM(bytes)/1024/1024/1024, 2) AS gb
   FROM dba_segments
   WHERE tablespace_name = 'SYSAUX'
     AND segment_name IN ('SQLOBJ$PLAN','SQLOBJ$AUXDATA','SQL$TEXT','SQLOBJ$DATA')
   GROUP BY segment_name
   ORDER BY gb DESC;
   ```

4. **Deploy Scripts** (if not already deployed)
   ```bash
   # Connect to both servers
   # Upload all files from v1.0 directory
   
   # For P1RDS:
   cd /home/oracle/mohsen/v1.0  # or your target directory
   
   # For PAFPADM:
   cd /home/oracle/pafpadm/v1.0  # or your target directory
   ```

---

## 🎯 P1RDS Execution Plan

### Database: p1rds @ dcunx217
### Expected Space Recovery: ~312 GB
### Jobs: 10 cleanup jobs + 1 master orchestrator

### Step 1: Deploy Jobs (Friday - Do Once)

```sql
sqlplus / as sysdba

SET SERVEROUTPUT ON SIZE UNLIMITED

-- Register all 10 cleanup jobs
@p1rds/p1rds_cleanup_jobs.sql

-- Create the master orchestrator
@p1rds/p1rds_master_job.sql

-- Verify registration
SELECT job_name, enabled, state, comments
FROM dba_scheduler_jobs
WHERE job_name LIKE 'P1RDS%'
ORDER BY job_name;
```

**Expected:** 11 jobs total (10 cleanup + 1 master), all DISABLED

---

### Step 2: Saturday Morning - Launch Master Job

```sql
sqlplus / as sysdba

-- Start the master orchestrator (it will handle everything)
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_MASTER_CLEANUP', use_current_session => FALSE);
```

**What happens automatically:**
- Master job runs jobs in sequence: 2020_2012 → 2023 → 2022_Q1-Q4 → 2021_Q1-Q4
- Maintains max 3 jobs running concurrently
- Monitors PGA (stops launch if >75%, resumes when <75%)
- Monitors FRA (stops if >85%, resumes when <85%)
- Monitors archive dest1 (stops if full/error, resumes when cleared)
- Auto-stops all jobs at 12:00 CDT (configurable CUTOFF_HOUR)
- Resumes automatically if you re-run it in next window

---

### Step 3: Monitor P1RDS (Open Separate Session)

```sql
-- Quick monitor script (refresh every 5-10 minutes)
@p1rds/p1rds_monitor.sql

-- Or watch the master job log
SELECT module, action
FROM v$session
WHERE module = 'P1RDS_MASTER_CLEANUP';

-- Check which cleanup jobs are running
SELECT job_name, elapsed_time, cpu_used
FROM dba_scheduler_running_jobs
WHERE job_name LIKE 'P1RDS_CLN_%';
```

---

## 🎯 PAFPADM Execution Plan

### Database: pafpadm
### Expected Space Recovery: ~510 GB (~11.5M baselines)
### Jobs: 11 cleanup jobs + 1 master orchestrator

### Step 1: Deploy Jobs (Friday - Do Once)

```sql
sqlplus / as sysdba

SET SERVEROUTPUT ON SIZE UNLIMITED

-- Register all 11 cleanup jobs
@pafpadm/pafpadm_cleanup_jobs.sql

-- Create the master orchestrator
@pafpadm/pafpadm_master_job.sql

-- Verify registration
SELECT job_name, enabled, state, comments
FROM dba_scheduler_jobs
WHERE job_name LIKE 'PAFPADM%'
ORDER BY job_name;
```

**Expected:** 12 jobs total (11 cleanup + 1 master), all DISABLED

---

### Step 2: Saturday Morning - Launch Master Job

```sql
sqlplus / as sysdba

-- Start the master orchestrator
EXEC DBMS_SCHEDULER.RUN_JOB('PAFPADM_MASTER_CLEANUP', use_current_session => FALSE);
```

**What happens automatically:**
- Master job processes all 11 jobs in sequence
- Maintains max 3 jobs running concurrently
- Smart PGA monitoring (75% threshold)
- FRA/storage monitoring (85% threshold)
- Auto-stops at 06:00 CDT (standard window)
- Last job (PAFPADM_CLN_2025_OLDER) includes DROP_AND_SHRINK

---

### Step 3: Monitor PAFPADM (Open Separate Session)

```sql
-- Quick monitor script
@pafpadm/pafpadm_monitor.sql

-- Watch the master job
SELECT module, action
FROM v$session
WHERE module = 'PAFPADM_MASTER_CLEANUP';

-- Check cleanup jobs status
SELECT job_name, elapsed_time, cpu_used
FROM dba_scheduler_running_jobs
WHERE job_name LIKE 'PAFPADM_CLN_%';
```

---

## 📊 Real-Time Monitoring Dashboard

### Key Metrics to Watch (Both Databases)

```sql
-- === FRA Health (Must stay < 85%) ===
SELECT ROUND(space_used * 100 / NULLIF(space_limit, 0), 1) AS fra_pct
FROM v$recovery_file_dest;

-- === PGA Health (Will auto-pause at 75%, panic at 90%) ===
SELECT 
    ROUND(value/1024/1024/1024, 1) AS pga_used_gb,
    ROUND(100 * value / (SELECT value FROM v$pgastat WHERE name = 'aggregate PGA target parameter'), 1) AS pga_pct
FROM v$pgastat
WHERE name = 'total PGA allocated';

-- === Baseline Progress ===
SELECT COUNT(*) AS remaining_baselines
FROM SYS.SQLOBJ$
WHERE obj_type = 2;

-- === Job History (Last 5 runs) ===
SELECT job_name, log_date, status, additional_info
FROM dba_scheduler_job_run_details
WHERE job_name LIKE '%MASTER_CLEANUP'
ORDER BY log_date DESC
FETCH FIRST 5 ROWS ONLY;

-- === Detailed Progress Report ===
SELECT 
    report_date,
    bulk_target,
    baselines_before,
    plans_dropped,
    remaining_cnt,
    ROUND(plans_dropped / NULLIF(baselines_before, 0) * 100, 1) AS pct_done,
    elapsed_hours,
    ROUND(plans_dropped / NULLIF(elapsed_hours, 0)) AS plans_per_hour,
    stop_reason
FROM sysaux_spm_report_log
WHERE report_type = 'BULK_CLEANUP'
  AND parent_id IS NULL
ORDER BY report_id DESC
FETCH FIRST 10 ROWS ONLY;
```

---

## ⚠️ Troubleshooting & Recovery

### Scenario 1: Master Job Stopped (Time Limit or Storage)

**Check Why:**
```sql
SELECT stop_reason
FROM sysaux_spm_report_log
WHERE report_type = 'BULK_CLEANUP'
ORDER BY report_id DESC
FETCH FIRST 1 ROW ONLY;
```

**Recovery Actions:**

| Stop Reason | Action | Command |
|-------------|--------|---------|
| `MAX_HOURS` (Time limit) | Resume in next window | Re-run `DBMS_SCHEDULER.RUN_JOB('..._MASTER_CLEANUP')` |
| `FRA_LIMIT` | Clear FRA space (backup/delete archivelogs) | Check backups, then re-run master job |
| `DEST1_FULL` | Clear log_archive_dest_1 filesystem | Free space on dest1, then re-run master job |
| `PGA_LIMIT` | Wait for memory to settle | Wait 15-30 min, then re-run master job |

**Resume Command (Both):**
```sql
-- P1RDS
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_MASTER_CLEANUP', use_current_session => FALSE);

-- PAFPADM
EXEC DBMS_SCHEDULER.RUN_JOB('PAFPADM_MASTER_CLEANUP', use_current_session => FALSE);
```

---

### Scenario 2: Individual Job Failed (ORA-38131 Race Condition)

**This is handled automatically** - v1.0 code silently skips concurrent drop conflicts.

Check job status:
```sql
SELECT job_name, status, error#, additional_info
FROM dba_scheduler_job_run_details
WHERE job_name LIKE '%_CLN_%'
  AND status != 'SUCCEEDED'
ORDER BY log_date DESC;
```

If a job failed for other reasons, manually restart it:
```sql
EXEC DBMS_SCHEDULER.RUN_JOB('<failed_job_name>', use_current_session => FALSE);
```

---

### Scenario 3: Need to Pause Everything

**Emergency Stop:**
```sql
-- Stop master job
EXEC DBMS_SCHEDULER.STOP_JOB('P1RDS_MASTER_CLEANUP');
EXEC DBMS_SCHEDULER.STOP_JOB('PAFPADM_MASTER_CLEANUP');

-- Stop all running cleanup jobs (run on both DBs)
BEGIN
    FOR r IN (SELECT job_name FROM dba_scheduler_running_jobs WHERE job_name LIKE '%_CLN_%') LOOP
        DBMS_SCHEDULER.STOP_JOB(r.job_name, force => TRUE);
    END LOOP;
END;
/
```

---

## ✅ Post-Weekend Verification

### Sunday After Completion:

```sql
-- === Final Space Report (Both Databases) ===
@p1rds/p1rds_post_window2_report.sql  -- For P1RDS

-- Or manually:
EXEC sysaux_spm_admin_pkg.report_all;

-- === Count Remaining Baselines ===
SELECT COUNT(*) AS remaining_baselines
FROM SYS.SQLOBJ$ WHERE obj_type = 2;

-- === Space Reclaimed ===
SELECT segment_name, ROUND(SUM(bytes)/1024/1024/1024, 2) AS gb_after
FROM dba_segments
WHERE tablespace_name = 'SYSAUX'
  AND segment_name IN ('SQLOBJ$PLAN','SQLOBJ$AUXDATA','SQL$TEXT','SQLOBJ$DATA')
GROUP BY segment_name
ORDER BY gb_after DESC;

-- Compare with Friday's baseline snapshot
```

### Success Criteria:

**P1RDS:**
- [ ] ~8-9M baselines dropped (target: ~10M total)
- [ ] ~280-310 GB space reclaimed from SYSAUX
- [ ] No ORA-04036 (PGA) errors
- [ ] FRA stayed below 85% throughout

**PAFPADM:**
- [ ] ~10-11M baselines dropped (target: ~11.5M total)
- [ ] ~450-510 GB space reclaimed from SYSAUX
- [ ] All 11 jobs completed successfully
- [ ] Final job completed DROP_AND_SHRINK phase

---

## 📧 Post-Execution Report Template

```
Subject: [SUCCESS] Weekend SYSAUX Cleanup - P1RDS & PAFPADM

Database: P1RDS @ dcunx217
- Baselines Before:  <from Friday snapshot>
- Baselines After:   <from Sunday check>
- Baselines Dropped: <difference>
- Space Reclaimed:   <GB difference>
- Duration:          <total hours>
- Throughput:        <baselines per hour>
- Stop Reason:       <MAX_HOURS | COMPLETED>

Database: PAFPADM
- Baselines Before:  <from Friday snapshot>
- Baselines After:   <from Sunday check>
- Baselines Dropped: <difference>
- Space Reclaimed:   <GB difference>
- Duration:          <total hours>
- Throughput:        <baselines per hour>
- Stop Reason:       <MAX_HOURS | COMPLETED>

Issues: None / <describe any issues>
FRA Max Usage: <percentage>
PGA Max Usage: <percentage>

Next Steps: <schedule next cleanup or mark complete>
```

---

## 🔧 Configuration Notes

### If You Need to Adjust Settings:

**Extend Time Window:**
```sql
-- Edit before deployment (default is 6:00 for PAFPADM, 12:00 for P1RDS)
-- In p1rds_master_job.sql:  DEFINE CUTOFF_HOUR = 12
-- In pafpadm_master_job.sql: DEFINE CUTOFF_HOUR = 6

-- Or pass at runtime:
EXEC p1rds_run_master_cleanup(p_cutoff_hour => 14);  -- Extends to 14:00
```

**Adjust PGA Threshold:**
```sql
-- Edit in cleanup job files before deployment:
-- p1rds_cleanup_jobs.sql:  line 409: p_max_pga_pct => 75
-- pafpadm_cleanup_jobs.sql: DEFINE PGA_PCT = 75

-- Increase to 85 for less conservative approach
-- Decrease to 65 for more conservative approach
```

**Change Concurrency:**
```sql
-- Edit master job files:
-- p1rds_master_job.sql:  l_max_jobs CONSTANT NUMBER := 3;
-- pafpadm_master_job.sql: l_max_jobs CONSTANT NUMBER := 3;

-- Increase to 5 for more parallelism (watch PGA!)
-- Decrease to 2 for more conservative approach
```

---

## 📚 Quick Reference Files

| File | Purpose |
|------|---------|
| `p1rds_cleanup_jobs.sql` | Register 10 P1RDS cleanup jobs |
| `p1rds_master_job.sql` | Create P1RDS orchestrator |
| `p1rds_monitor.sql` | Real-time P1RDS monitoring |
| `p1rds_pre_window2_baseline.sql` | Friday baseline snapshot |
| `p1rds_post_window2_report.sql` | Sunday completion report |
| `pafpadm_cleanup_jobs.sql` | Register 11 PAFPADM cleanup jobs |
| `pafpadm_master_job.sql` | Create PAFPADM orchestrator |
| `pafpadm_monitor.sql` | Real-time PAFPADM monitoring |
| `sysaux_spm_admin_pkg.sql` | Core admin package (if updates needed) |
| `sysaux_spm_mgmt_pkg.sql` | Core mgmt package (if updates needed) |

---

## 🎉 Weekend Execution Summary

**Friday PM:** Deploy scripts, verify jobs, take baseline snapshots  
**Saturday 00:00:** Launch both master jobs, start monitoring  
**Saturday-Sunday:** Monitor progress every 1-2 hours, respond to alerts  
**Sunday AM:** Verify completion, generate reports, notify stakeholders  

**Your v1.0 features will automatically:**
- ✅ Prevent ORA-04036 PGA crashes
- ✅ Handle FRA pressure gracefully
- ✅ Resume after resource constraints clear
- ✅ Stop at maintenance window end
- ✅ Process millions of baselines safely

---

**Good luck with your weekend execution! 🚀**
