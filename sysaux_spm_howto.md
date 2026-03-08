-- =====================================================================
-- SYSAUX SPM Toolkit v1.4 — How-To Execution Guide
-- =====================================================================
-- All procedures are called via the sysaux_spm_admin_pkg package.
-- Connect as SYS/SYSDBA. Always SET SERVEROUTPUT ON before running.
--
-- One-time setup:
--   sqlplus / as sysdba
--   @0-setup_sysaux_spm.sql
-- =====================================================================


-- =====================
-- 0. PREREQUISITES
-- =====================
sqlplus / as sysdba
SET SERVEROUTPUT ON SIZE UNLIMITED


-- =====================
-- 1. REPORT — Full Inventory (no changes)
-- =====================
-- Generates a SYSAUX/SMB/AWR health report. Safe to run anytime.
EXEC sysaux_spm_admin_pkg.report_all;

-- Detailed report (includes per-status breakdown):
EXEC sysaux_spm_admin_pkg.report_all(p_detail_level => 'DETAIL');


-- =====================
-- 2. MANAGEMENT — Policy & Governance
-- =====================

-- 2a: Report current SPM policies (retention, budget, capture, autopurge) — no changes
EXEC sysaux_spm_admin_pkg.mgmt;

-- 2b: Adjust retention/budget thresholds (example: 26 weeks, 5% budget)
EXEC sysaux_spm_admin_pkg.mgmt(p_mode => 'ADJUST', p_retention_weeks => 26, p_space_budget_pct => 5);

-- 2c: Set capture filters (only matters if capture is enabled)
EXEC sysaux_spm_admin_pkg.mgmt(p_mode => 'FILTERS', p_capture_schema => 'APPUSER', p_exclude_sql_like => '%MONITOR%');

-- 2d: Flip AUTOPURGE=NO to YES for safe subset (non-accepted, non-fixed)
EXEC sysaux_spm_admin_pkg.mgmt(p_mode => 'AUTOPURGE');


-- =====================
-- 3. CLEANUP — Drop Disabled Baselines
-- =====================
-- Targets: disabled baselines (AUTOPURGE=YES by default).

-- 3a: Preview what would be dropped (no changes)
EXEC sysaux_spm_admin_pkg.cleanup;

-- 3b: Drop disabled baselines only (no shrink)
EXEC sysaux_spm_admin_pkg.cleanup(p_mode => 'DROP_ONLY');

-- 3c: Drop + shrink SMB tables (reclaim SYSAUX space, run off-hours)
-- v1.4 shrink: per-table error handling, size reporting, largest-first order.
-- Each table/LOB shrinks independently — one failure won't stop the rest.
EXEC sysaux_spm_admin_pkg.cleanup(p_mode => 'DROP_AND_SHRINK');

-- 3d: Include AUTOPURGE=NO baselines in cleanup (more aggressive)
EXEC sysaux_spm_admin_pkg.cleanup(p_mode => 'DROP_ONLY', p_exclude_autopurge_no => 'NO');


-- =====================
-- 4. AWR DATA MANAGEMENT
-- =====================

-- 4a: Report AWR space/snapshot inventory (no changes)
EXEC sysaux_spm_admin_pkg.handle_awr_data;

-- 4b: Purge AWR snapshots older than 6 months (batch purge, no shrink)
EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 6, p_mode => 'PURGE');

-- 4c: Purge + shrink AWR tables (top 20 WRH$ tables by size, run off-hours)
EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 6, p_mode => 'PURGE_AND_SHRINK');


-- =====================
-- 5. AWR POLICY — Retention & Interval
-- =====================

-- 5a: Report current AWR retention and snapshot interval
EXEC sysaux_spm_admin_pkg.set_awr_policy;

-- 5b: Set AWR retention to 180 days, keep current interval
EXEC sysaux_spm_admin_pkg.set_awr_policy(p_retention_days => 180, p_mode => 'APPLY');

-- 5c: Set both retention (90 days) and interval (30 minutes)
EXEC sysaux_spm_admin_pkg.set_awr_policy(p_retention_days => 90, p_interval_minutes => 30, p_mode => 'APPLY');


-- =====================
-- 6. RUN ALL — Combined Management + Cleanup + AWR
-- =====================

-- 6a: Report only (no changes)
EXEC sysaux_spm_admin_pkg.run_all;

-- 6b: Run all with cleanup drop + shrink
EXEC sysaux_spm_admin_pkg.run_all(p_cleanup_mode => 'DROP_AND_SHRINK');

-- 6c: Run all including AWR purge + shrink
EXEC sysaux_spm_admin_pkg.run_all(p_cleanup_mode => 'DROP_AND_SHRINK', p_include_awr => 'YES', p_awr_months_to_keep => 6, p_awr_mode => 'PURGE_AND_SHRINK');


-- =====================================================================
-- 7. BULK CLEANUP (Large 500GB+ SYSAUX Databases)
-- =====================================================================
-- For databases with millions of baselines. Cursor-based batch processing
-- avoids TEMP exhaustion. Always preview first, then drop, then shrink.

-- B1: Preview not-accepted baselines older than 6 months (no changes)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_target => 'NOT_ACCEPTED', p_created_before_months => 6);

-- B2: Drop not-accepted baselines (safest target)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 6);

-- B3: Preview never-executed baselines
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_target => 'NEVER_EXECUTED', p_created_before_months => 6);

-- B4: Drop never-executed baselines
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NEVER_EXECUTED', p_created_before_months => 6);

-- B5: Preview ALL stale (created + last_executed older than cutoff, not fixed) — review carefully!
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_target => 'ALL_STALE', p_created_before_months => 6);

-- B6: Drop all stale baselines
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'ALL_STALE', p_created_before_months => 6);

-- B7: Drop + shrink after all drops (run off-hours)
-- v1.4 shrink: per-table error handling, size reporting, largest-first.
-- Tables: SQL$, SQL$TEXT, SQLOBJ$, SQLOBJ$DATA, SQLOBJ$AUXDATA
-- LOBs:   7 LOB columns shrunk individually (SPARE2, COMP_DATA, SQL_TEXT)
-- Safety: each table/LOB has its own BEGIN/EXCEPTION — one failure won't stop others
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_AND_SHRINK', p_target => 'NOT_ACCEPTED', p_created_before_months => 0);


-- =====================
-- REFERENCE: Bulk Cleanup Targets
-- =====================
--   NOT_ACCEPTED    = baselines never evolved/accepted (safest)
--   NEVER_EXECUTED  = baselines never used by optimizer (medium risk)
--   ALL_STALE       = not created or executed within cutoff, not fixed (aggressive)
--
-- p_batch_size controls how many sql_handles are dropped per COMMIT (default 500).
-- Increase for faster processing, decrease if you need smaller transactions.
