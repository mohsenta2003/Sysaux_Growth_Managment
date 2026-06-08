-- =====================================================================
-- SYSAUX SPM Toolkit v1.0 — Sample Runbook (Production)
-- =====================================================================
-- Step-by-step execution plan for SYSAUX management on production DBs.
-- Copy, adjust parameters, and execute in order.
--
-- Prerequisites:
--   sqlplus / as sysdba
--   @0-setup_sysaux_spm.sql          -- one-time package install
--   SET SERVEROUTPUT ON SIZE UNLIMITED
-- =====================================================================


-- =====================
-- PHASE 1: ASSESS (read-only, safe anytime)
-- =====================

-- Step 1: Full inventory report
EXEC sysaux_spm_admin_pkg.report_all;

-- Step 2: Review SPM policies
EXEC sysaux_spm_admin_pkg.mgmt;

-- Step 3: Review AWR policies
EXEC sysaux_spm_admin_pkg.set_awr_policy;

-- Step 4: Review AWR space/snapshots
EXEC sysaux_spm_admin_pkg.handle_awr_data;


-- =====================
-- PHASE 2: GOVERN (optional policy tuning)
-- =====================

-- Step 5: Adjust SPM retention to 26 weeks, budget to 5%
EXEC sysaux_spm_admin_pkg.mgmt(p_mode => 'ADJUST', p_retention_weeks => 26, p_space_budget_pct => 5);

-- Step 6: Set capture filters (only if capture will be enabled)
EXEC sysaux_spm_admin_pkg.mgmt(p_mode => 'FILTERS', p_capture_schema => 'APPUSER', p_exclude_sql_like => '%MONITOR%');

-- Step 7: Flip AUTOPURGE=NO to YES for safe subset
EXEC sysaux_spm_admin_pkg.mgmt(p_mode => 'AUTOPURGE');

-- Step 8: Set AWR retention to 180 days
EXEC sysaux_spm_admin_pkg.set_awr_policy(p_retention_days => 180, p_mode => 'APPLY');


-- =====================
-- PHASE 3: CLEANUP — Standard (< 100GB SYSAUX)
-- =====================

-- Step 9: Preview cleanup candidates
EXEC sysaux_spm_admin_pkg.cleanup;

-- Step 10: Drop disabled baselines (no shrink)
EXEC sysaux_spm_admin_pkg.cleanup(p_mode => 'DROP_ONLY');

-- Step 11: Purge old AWR snapshots (keep 6 months)
EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 6, p_mode => 'PURGE');

-- Step 12: Drop + shrink all (off-hours maintenance window)
EXEC sysaux_spm_admin_pkg.cleanup(p_mode => 'DROP_AND_SHRINK');
EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 6, p_mode => 'PURGE_AND_SHRINK');


-- =====================
-- PHASE 3B: BULK CLEANUP — Large DBs (500GB+ SYSAUX)
-- =====================
-- Use bulk_cleanup for databases with millions of baselines.
-- Always preview → drop → shrink. Do NOT skip the preview step.

-- Step 13: Preview not-accepted baselines (safest, no changes)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_target => 'NOT_ACCEPTED', p_created_before_months => 6);

-- Step 14: Drop not-accepted baselines (with FRA safety + 8hr max)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 6, p_max_fra_pct => 85, p_max_hours => 8);

-- Step 15: Preview never-executed baselines
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_target => 'NEVER_EXECUTED', p_created_before_months => 6);

-- Step 16: Drop never-executed baselines
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NEVER_EXECUTED', p_created_before_months => 6, p_max_fra_pct => 85, p_max_hours => 8);

-- Step 17: Preview ALL stale baselines — REVIEW OUTPUT CAREFULLY
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_target => 'ALL_STALE', p_created_before_months => 6);

-- Step 18: Drop all stale baselines (after review)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'ALL_STALE', p_created_before_months => 6, p_max_fra_pct => 85, p_max_hours => 8);

-- Step 19: Purge old AWR snapshots
EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 6, p_mode => 'PURGE');

-- Step 20: Shrink everything (off-hours maintenance window)
-- SMB shrink: per-table, largest-first, with individual error handling
-- AWR shrink: top 20 WRH$ tables by size
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_AND_SHRINK', p_target => 'NOT_ACCEPTED', p_created_before_months => 0);
EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 6, p_mode => 'PURGE_AND_SHRINK');


-- =====================
-- PHASE 3C: SCHEDULER JOB — Automated Year-by-Year (512GB+ SYSAUX)
-- =====================
-- Instead of manual year-by-year, submit a background scheduler job.
-- Auto-detects year range from actual baseline data, skips empty years,
-- drops year-by-year (oldest first), then shrinks once at the end.
-- Edit parameters in the script, then run:
@submit_bulk_cleanup_job.sql
-- Monitor with the queries printed at the end of the script.


-- =====================
-- PHASE 4: VERIFY
-- =====================

-- Step 21: Final report — confirm space reclaimed
EXEC sysaux_spm_admin_pkg.report_all;


-- =====================
-- QUICK REFERENCE: Procedure Signatures
-- =====================
-- sysaux_spm_admin_pkg.report_all(p_spool_path, p_detail_level)
-- sysaux_spm_admin_pkg.mgmt(p_mode, p_retention_weeks, p_space_budget_pct, p_capture_schema, p_exclude_sql_like)
-- sysaux_spm_admin_pkg.cleanup(p_mode, p_exclude_autopurge_no)
-- sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep, p_mode)
-- sysaux_spm_admin_pkg.set_awr_policy(p_retention_days, p_interval_minutes, p_mode)
-- sysaux_spm_admin_pkg.run_all(p_cleanup_mode, p_exclude_autopurge_no, p_mgmt_mode, ...)
-- sysaux_spm_admin_pkg.bulk_cleanup(p_mode, p_target, p_created_before_months, p_created_after_months, p_batch_size, p_max_fra_pct, p_max_hours)
--
-- Mode values:
--   mgmt:         REPORT | ADJUST | FILTERS | AUTOPURGE
--   cleanup:      REPORT_ONLY | DROP_ONLY | DROP_AND_SHRINK
--   handle_awr:   REPORT_ONLY | PURGE | PURGE_AND_SHRINK
--   set_awr:      REPORT_ONLY | APPLY
--   bulk_cleanup:  REPORT_ONLY | DROP_ONLY | DROP_AND_SHRINK
--
-- Bulk targets: NOT_ACCEPTED | NEVER_EXECUTED | ALL_STALE
