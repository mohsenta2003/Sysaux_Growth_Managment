-- =====================================================================
-- SYSAUX SPM Toolkit v1.0 — How-To Execution Guide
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

-- B2: Drop not-accepted baselines (safest target, FRA safety + 8hr max)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 6, p_max_fra_pct => 85, p_max_hours => 8);

-- B3: Preview never-executed baselines
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_target => 'NEVER_EXECUTED', p_created_before_months => 6);

-- B4: Drop never-executed baselines
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NEVER_EXECUTED', p_created_before_months => 6, p_max_fra_pct => 85, p_max_hours => 8);

-- B5: Preview ALL stale (created + last_executed older than cutoff, not fixed) — review carefully!
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_target => 'ALL_STALE', p_created_before_months => 6);

-- B6: Drop all stale baselines
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'ALL_STALE', p_created_before_months => 6, p_max_fra_pct => 85, p_max_hours => 8);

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
--
-- p_max_fra_pct: auto-stop if FRA usage exceeds this % (default 85, 0=disable).
--   Protects against archive log destination filling up during large drops.
-- p_max_hours: auto-stop after N hours (default NULL=unlimited).
--   Re-run the same command to resume where it left off.
--
-- p_created_after_months: set a lower bound to create a time window.
--   Example: before=72, after=84 => only baselines created 6-7 years ago.
--   Default NULL = no lower bound (all baselines older than cutoff).


-- =====================================================================
-- 8. YEAR-BY-YEAR CLEANUP (Phased approach for very large databases)
-- =====================================================================
-- Use p_created_before_months + p_created_after_months to process one year at a time.
-- This limits archive log generation and allows stopping between windows.
--
-- OPTION A: AUTOMATED SCHEDULER JOB (RECOMMENDED)
-- Auto-detects year range from actual baseline data, skips empty years,
-- processes oldest-first with DROP_ONLY per year, then SHRINK once at the end.
-- FRA safety + max-hours apply per year. Re-run to resume after safety stop.
@submit_bulk_cleanup_job.sql

-- OPTION B: MANUAL YEAR-BY-YEAR
-- Example: baselines span 2017–2025 (today ~March 2026).
-- Process oldest year first, verify, then proceed to next year.

-- Year 2017 (created 96–108 months ago): preview then drop
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_target => 'NOT_ACCEPTED', p_created_before_months => 96, p_created_after_months => 108);
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 96, p_created_after_months => 108, p_max_fra_pct => 85, p_max_hours => 8);

-- Year 2018 (84–96 months ago)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 84, p_created_after_months => 96, p_max_fra_pct => 85, p_max_hours => 8);

-- Year 2019 (72–84 months ago)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 72, p_created_after_months => 84, p_max_fra_pct => 85, p_max_hours => 8);

-- Year 2020 (60–72 months ago)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 60, p_created_after_months => 72, p_max_fra_pct => 85, p_max_hours => 8);

-- Year 2021 (48–60 months ago)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 48, p_created_after_months => 60, p_max_fra_pct => 85, p_max_hours => 8);

-- Year 2022 (36–48 months ago)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 36, p_created_after_months => 48, p_max_fra_pct => 85, p_max_hours => 8);

-- Year 2023 (24–36 months ago)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 24, p_created_after_months => 36, p_max_fra_pct => 85, p_max_hours => 8);

-- Year 2024 (12–24 months ago)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 12, p_created_after_months => 24, p_max_fra_pct => 85, p_max_hours => 8);

-- Shrink ONCE after all yearly drops are complete (off-hours)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_AND_SHRINK', p_target => 'NOT_ACCEPTED', p_created_before_months => 0);

-- TIP: Repeat the same year-by-year pattern with p_target => 'NEVER_EXECUTED' or 'ALL_STALE' as needed.
