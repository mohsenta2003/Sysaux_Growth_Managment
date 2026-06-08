# Weekend Execution Quick Checklist

**Databases:** P1RDS & PAFPADM  
**Date:** Weekend of May 22-24, 2026  
**Your Status:** ✅ Code is v1.0-ready, no migration needed

---

## 📅 Friday Evening (May 23, 2026)

### P1RDS Setup
```sql
sqlplus / as sysdba @dcunx217:1521/p1rds
SET SERVEROUTPUT ON SIZE UNLIMITED

-- 0. 🔄 RECREATE PACKAGES (DO THIS FIRST!)
-- This automatically backs up, recreates, and restores log history
@0-setup_sysaux_spm.sql

-- Verify all packages compiled: STATUS should be 'VALID'
SELECT object_name, status FROM dba_objects WHERE object_name LIKE 'SYSAUX_SPM%';

-- 1. Take baseline snapshot
@p1rds/p1rds_pre_window2_baseline.sql
-- Save output to file for comparison

-- 2. Register cleanup jobs (if not already done)
@p1rds/p1rds_cleanup_jobs.sql

-- 3. Create master orchestrator (if not already done)
@p1rds/p1rds_master_job.sql

-- 4. Verify 11 jobs registered (10 cleanup + 1 master)
SELECT job_name, enabled, state
FROM dba_scheduler_jobs
WHERE job_name LIKE 'P1RDS%'
ORDER BY job_name;
-- Expected: 11 rows, all DISABLED
```

### PAFPADM Setup
```sql
sqlplus / as sysdba @<pafpadm_connection>
SET SERVEROUTPUT ON SIZE UNLIMITED

-- 0. 🔄 RECREATE PACKAGES (DO THIS FIRST!)
-- This automatically backs up, recreates, and restores log history
@0-setup_sysaux_spm.sql

-- Verify all packages compiled: STATUS should be 'VALID'
SELECT object_name, status FROM dba_objects WHERE object_name LIKE 'SYSAUX_SPM%';

-- 1. Take baseline snapshot
SELECT COUNT(*) AS total_baselines FROM SYS.SQLOBJ$ WHERE obj_type = 2;
SELECT segment_name, ROUND(SUM(bytes)/1024/1024/1024,2) AS gb
FROM dba_segments
WHERE tablespace_name='SYSAUX'
  AND segment_name IN ('SQLOBJ$PLAN','SQLOBJ$AUXDATA','SQL$TEXT','SQLOBJ$DATA')
GROUP BY segment_name;
-- Save output to file

-- 2. Register cleanup jobs (if not already done)
@pafpadm/pafpadm_cleanup_jobs.sql

-- 3. Create master orchestrator (if not already done)
@pafpadm/pafpadm_master_job.sql

-- 4. Verify 12 jobs registered (11 cleanup + 1 master)
SELECT job_name, enabled, state
FROM dba_scheduler_jobs
WHERE job_name LIKE 'PAFPADM%'
ORDER BY job_name;
-- Expected: 12 rows, all DISABLED
```

### Pre-Weekend Verification
- [ ] ✅ **Packages recreated on both databases** (Step 0 - critical!)
- [ ] Both databases have jobs registered
- [ ] Baseline snapshots saved
- [ ] Recent backups verified
- [ ] Monitoring scripts tested (`@p1rds/p1rds_monitor.sql`)
- [ ] Team notified of maintenance window

---

## 🚀 Saturday Morning (May 24, 2026)

### Launch P1RDS Cleanup (00:00 - 12:00 window)
```sql
sqlplus / as sysdba @dcunx217:1521/p1rds

-- Start master orchestrator
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_MASTER_CLEANUP', use_current_session => FALSE);

-- Verify it started
SELECT job_name, elapsed_time 
FROM dba_scheduler_running_jobs 
WHERE job_name = 'P1RDS_MASTER_CLEANUP';
```

### Launch PAFPADM Cleanup (00:00 - 06:00 window)
```sql
sqlplus / as sysdba @<pafpadm_connection>

-- Start master orchestrator
EXEC DBMS_SCHEDULER.RUN_JOB('PAFPADM_MASTER_CLEANUP', use_current_session => FALSE);

-- Verify it started
SELECT job_name, elapsed_time 
FROM dba_scheduler_running_jobs 
WHERE job_name = 'PAFPADM_MASTER_CLEANUP';
```

**✅ Done! Master jobs will handle everything automatically.**

---

## 👀 Monitoring Throughout Weekend

### Every 1-2 Hours (Both Databases)

```sql
-- Quick status
@p1rds/p1rds_monitor.sql     -- For P1RDS
@pafpadm/pafpadm_monitor.sql -- For PAFPADM

-- Or manual checks:

-- 1. Which jobs are running?
SELECT job_name, elapsed_time, cpu_used
FROM dba_scheduler_running_jobs
WHERE job_name LIKE '%_CLN_%' OR job_name LIKE '%_MASTER_%';

-- 2. FRA health (must stay < 85%)
SELECT ROUND(space_used*100/NULLIF(space_limit,0),1) AS fra_pct
FROM v$recovery_file_dest;

-- 3. Progress
SELECT COUNT(*) AS remaining_baselines
FROM SYS.SQLOBJ$ WHERE obj_type = 2;
```

### Alert Thresholds

| Metric | Threshold | Action |
|--------|-----------|--------|
| FRA % | ≥ 85% | Master auto-pauses, check backup status |
| PGA % | ≥ 75% | Master auto-pauses, wait 15-30 min |
| No progress | > 30 min | Check logs, may need to manually restart a job |

---

## 🛠️ If Something Goes Wrong

### Master Job Stopped
```sql
-- Check why
SELECT stop_reason
FROM sysaux_spm_report_log
WHERE report_type='BULK_CLEANUP'
ORDER BY report_id DESC
FETCH FIRST 1 ROW ONLY;

-- Resume (after fixing issue)
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_MASTER_CLEANUP', use_current_session => FALSE);
-- or
EXEC DBMS_SCHEDULER.RUN_JOB('PAFPADM_MASTER_CLEANUP', use_current_session => FALSE);
```

### Emergency Stop All Jobs
```sql
-- Stop master
EXEC DBMS_SCHEDULER.STOP_JOB('P1RDS_MASTER_CLEANUP');

-- Stop all cleanup jobs
BEGIN
  FOR r IN (SELECT job_name FROM dba_scheduler_running_jobs 
            WHERE job_name LIKE '%_CLN_%') LOOP
    DBMS_SCHEDULER.STOP_JOB(r.job_name, force => TRUE);
  END LOOP;
END;
/
```

### FRA Full (≥85%)
1. Check backup status: `SELECT * FROM v$backup_set ORDER BY completion_time DESC;`
2. Delete obsolete archives (if backup complete): `RMAN> DELETE NOPROMPT ARCHIVELOG ALL COMPLETED BEFORE 'SYSDATE-1';`
3. Resume master job once FRA < 80%

---

## ✅ Sunday Verification (May 25, 2026)

### P1RDS Final Report
```sql
sqlplus / as sysdba @dcunx217:1521/p1rds

-- Generate post-window report
@p1rds/p1rds_post_window2_report.sql

-- Or manual:
EXEC sysaux_spm_admin_pkg.report_all;

SELECT COUNT(*) AS final_baselines 
FROM SYS.SQLOBJ$ WHERE obj_type = 2;
```

**Expected Results:**
- Baselines dropped: ~8-10 million
- Space reclaimed: ~280-310 GB
- All jobs show STATUS='SUCCEEDED' (or STOPPED with graceful stop_reason)

### PAFPADM Final Report
```sql
sqlplus / as sysdba @<pafpadm_connection>

EXEC sysaux_spm_admin_pkg.report_all;

SELECT COUNT(*) AS final_baselines 
FROM SYS.SQLOBJ$ WHERE obj_type = 2;
```

**Expected Results:**
- Baselines dropped: ~10-11 million
- Space reclaimed: ~450-510 GB
- Last job completed DROP_AND_SHRINK phase

### Success Criteria Checklist

**P1RDS:**
- [ ] Master job completed or stopped gracefully
- [ ] No ORA-04036 (PGA) errors
- [ ] FRA stayed below 85%
- [ ] ~10M baselines dropped
- [ ] ~300GB space reclaimed

**PAFPADM:**
- [ ] Master job completed or stopped gracefully
- [ ] No ORA-04036 (PGA) errors
- [ ] FRA stayed below 85%
- [ ] ~11M baselines dropped
- [ ] ~500GB space reclaimed

---

## 📧 Post-Weekend Report

**To:** DBA Team, Management  
**Subject:** [SUCCESS] Weekend SYSAUX Cleanup Complete - P1RDS & PAFPADM

```
Weekend SYSAUX Cleanup Summary
===============================

P1RDS @ dcunx217
-----------------
Before:  [XX,XXX,XXX] baselines, [XXX] GB SYSAUX
After:   [XX,XXX,XXX] baselines, [XXX] GB SYSAUX
Dropped: [X,XXX,XXX] baselines (~XXX GB reclaimed)
Duration: XX hours
Status: ✅ SUCCESS / ⚠️ PARTIAL (specify)

PAFPADM
-------
Before:  [XX,XXX,XXX] baselines, [XXX] GB SYSAUX
After:   [XX,XXX,XXX] baselines, [XXX] GB SYSAUX
Dropped: [XX,XXX,XXX] baselines (~XXX GB reclaimed)
Duration: XX hours
Status: ✅ SUCCESS / ⚠️ PARTIAL (specify)

Issues: None / [Describe any issues]

v1.0 Features Performance:
- Smart PGA Protection: ✅ No ORA-04036 errors
- Auto-Resume: ✅ Worked as expected / Not tested
- FRA Monitoring: ✅ Stayed within limits
- Parallel Orchestration: ✅ Max 3 jobs, efficient

Next Steps:
- Monitor production performance for 48 hours
- Schedule next cleanup: [Date] or quarterly maintenance

Prepared by: [Your Name]
Date: May 25, 2026
```

---

## 📁 Files You Need

**Location:** `c:\temp\sysaux\v1.0\`

**For Execution:**
- `p1rds/p1rds_cleanup_jobs.sql` - Register P1RDS jobs
- `p1rds/p1rds_master_job.sql` - Create P1RDS orchestrator
- `pafpadm/pafpadm_cleanup_jobs.sql` - Register PAFPADM jobs
- `pafpadm/pafpadm_master_job.sql` - Create PAFPADM orchestrator

**For Monitoring:**
- `p1rds/p1rds_monitor.sql` - Real-time P1RDS monitoring
- `pafpadm/pafpadm_monitor.sql` - Real-time PAFPADM monitoring
- `p1rds/p1rds_pre_window2_baseline.sql` - Friday snapshot
- `p1rds/p1rds_post_window2_report.sql` - Sunday report

**For Reference:**
- `WEEKEND_EXECUTION_PLAN.md` - Detailed step-by-step guide
- `VERSION_CHANGES_MIGRATION.md` - What changed in v1.0
- `v1.0_Release_Notes.txt` - Summary of features and prior success
- `DESIGN.md` - Architecture details
- `sysaux_spm_howto.md` - All procedure options

---

## 🎯 Key Points to Remember

1. ✅ **Your code is ready** - v1.0 folder contains v1.0 features
2. ✅ **Master job does everything** - just launch and monitor
3. ✅ **Auto-resume works** - if jobs pause, they'll restart when resources clear
4. ✅ **FRA/PGA protected** - no manual intervention needed
5. ✅ **Graceful stop at cutoff** - P1RDS stops at 12:00, PAFPADM at 06:00

---

## ⏱️ Time Estimates

**Friday Setup:** 30-45 minutes per database  
**Saturday Launch:** 5 minutes per database  
**Monitoring:** 10 minutes every 1-2 hours  
**Sunday Verification:** 30 minutes per database

**Total hands-on time:** ~3-4 hours over 3 days  
**Automated execution:** Master jobs handle the rest

---

## 🎉 You're Ready!

Your v1.0 toolkit has already proven successful:
- **P1RDS Phase 3:** Dropped 9.7M baselines at 320-350k/hour
- **PGA monitoring:** Prevented crashes during 88% PGA spike
- **FRA handling:** Stayed at 0% throughout
- **Orchestration:** Flawlessly sustained 3 parallel jobs

**This weekend will be a repeat of that success. Good luck! 🚀**

---

**Quick Access:**
- Main Plan: `WEEKEND_EXECUTION_PLAN.md`
- This Checklist: `WEEKEND_QUICK_CHECKLIST.md`
- Version Info: `VERSION_CHANGES_MIGRATION.md`
