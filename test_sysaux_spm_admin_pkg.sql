-- ============================================================
-- SYSAUX SPM & AWR Admin Package - Test & Usage Guide
-- ============================================================
-- Version: 1.1
-- Date: February 2026
-- ============================================================

-- ============================================================
-- SECTION 1: INITIAL SETUP (RUN ONCE BEFORE FIRST USE)
-- ============================================================
-- Before using any commands, run the setup script:
--
-- @0-setup_sysaux_spm.sql
--
-- This creates:
--   - SYSAUX_SPM_REPORT_LOG table (for logging)
--   - SYSAUX_SPM_REPORT_LOG_SEQ sequence
--   - sysaux_spm_mgmt_pkg package (core logic)
--   - sysaux_spm_admin_pkg package (user interface)

-- ============================================================
-- SECTION 2: RECOMMENDED USAGE SCENARIOS
-- ============================================================
-- 
-- SCENARIO A: Daily/Weekly Health Check (READ-ONLY, SAFE)
-- -------------------------------------------------------
-- SET SERVEROUTPUT ON SIZE UNLIMITED
-- EXEC sysaux_spm_admin_pkg.report_all;                    -- Summary
-- EXEC sysaux_spm_admin_pkg.report_all(NULL, 'DETAILED');  -- Detailed
--
-- SCENARIO B: SPM Baseline Cleanup Only
-- -------------------------------------
-- Step 1: Report first (see what will be dropped)
-- EXEC sysaux_spm_admin_pkg.run_all;
-- Step 2: Drop unused baselines
-- EXEC sysaux_spm_admin_pkg.run_all(p_cleanup_mode => 'DROP_ONLY');
-- Step 3: Drop and shrink to reclaim space
-- EXEC sysaux_spm_admin_pkg.run_all(p_cleanup_mode => 'DROP_AND_SHRINK');
--
-- SCENARIO C: AWR Cleanup Only
-- ----------------------------
-- Step 1: Report first (see what will be purged)
-- EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 6, p_mode => 'REPORT_ONLY');
-- Step 2: Purge old snapshots (deletes data)
-- EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 6, p_mode => 'PURGE');
-- Step 3: Purge and shrink (deletes data + reclaims space)
-- EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 6, p_mode => 'PURGE_AND_SHRINK');
--
-- SCENARIO D: Full Cleanup (SPM + AWR Combined)
-- ---------------------------------------------
-- Step 1: Report both SPM and AWR (safe)
-- EXEC sysaux_spm_admin_pkg.run_all(p_include_awr => 'YES');
-- Step 2: Full cleanup with shrink (CAUTION!)
-- BEGIN
--   sysaux_spm_admin_pkg.run_all(
--     p_cleanup_mode       => 'DROP_AND_SHRINK',
--     p_include_awr        => 'YES',
--     p_awr_months_to_keep => 6,
--     p_awr_mode           => 'PURGE_AND_SHRINK'
--   );
-- END;
-- /
--
-- SCENARIO E: Adjust SPM Retention Policy
-- ---------------------------------------
-- Check current settings:
-- EXEC sysaux_spm_admin_pkg.mgmt(p_mode => 'REPORT');
-- Change retention to 26 weeks (6 months):
-- EXEC sysaux_spm_admin_pkg.mgmt(p_mode => 'ADJUST', p_retention_weeks => 26);
--
-- SCENARIO F: Set AWR Retention Policy
-- -------------------------------------
-- Check current AWR policy (report only):
-- EXEC sysaux_spm_admin_pkg.set_awr_policy;
-- Set AWR retention to 6 months (180 days):
-- EXEC sysaux_spm_admin_pkg.set_awr_policy(p_retention_days => 180, p_mode => 'APPLY');
-- Set AWR retention to 3 months with 30-minute interval:
-- EXEC sysaux_spm_admin_pkg.set_awr_policy(p_retention_days => 90, p_interval_minutes => 30, p_mode => 'APPLY');

-- ============================================================
-- SECTION 3: MODE OPTIONS REFERENCE
-- ============================================================
--
-- SPM CLEANUP MODES (p_cleanup_mode):
--   'REPORT_ONLY'     - Report only, no changes (default)
--   'DROP_ONLY'       - Drop unused baselines
--   'DROP_AND_SHRINK' - Drop + shrink tables to reclaim space
--
-- AWR MODES (p_mode or p_awr_mode):
--   'REPORT_ONLY'     - Report only, no changes (default)
--   'PURGE'           - Delete old snapshots (space not reclaimed)
--   'PURGE_AND_SHRINK'- Delete + shrink tables to reclaim space
--
-- SPM MANAGEMENT MODES (p_mgmt_mode):
--   'REPORT'   - Report current settings (default)
--   'ADJUST'   - Adjust retention/space policy
--   'FILTERS'  - Configure capture filters
--   'AUTOPURGE'- Enable autopurge for baselines
--
-- RETENTION OPTIONS:
--   p_retention_weeks:   13=3mo, 26=6mo, 53=1yr (default)
--   p_awr_months_to_keep: 1, 3, 6, 12 months
--
-- AWR POLICY MODES (p_mode for set_awr_policy):
--   'REPORT_ONLY'     - Report current policy, no changes (default)
--   'APPLY'           - Apply new retention/interval settings
--
-- AWR RETENTION OPTIONS (p_retention_days):
--   30=1mo, 90=3mo, 180=6mo (default), 365=1yr

-- ============================================================
-- SECTION 4: SAFE TESTS (READ-ONLY - NO DATA CHANGES)
-- Run this script to test all report functions
-- ============================================================
SET SERVEROUTPUT ON SIZE UNLIMITED
SET LINESIZE 200
SET PAGESIZE 50

PROMPT
PROMPT ============================================================
PROMPT RUNNING SAFE TESTS (READ-ONLY - NO DATA CHANGES)
PROMPT ============================================================

-- TEST 1: Summary Report
PROMPT
PROMPT === TEST 1: Summary Report ===
EXEC sysaux_spm_admin_pkg.report_all;

-- TEST 2: Detailed Report
PROMPT
PROMPT === TEST 2: Detailed Report ===
EXEC sysaux_spm_admin_pkg.report_all(NULL, 'DETAILED');

-- TEST 3: SPM Run All (Report Only)
PROMPT
PROMPT === TEST 3: SPM Run All (Report Only) ===
EXEC sysaux_spm_admin_pkg.run_all;

-- TEST 4: SPM + AWR Run All (Report Only)
PROMPT
PROMPT === TEST 4: SPM + AWR Run All (Report Only) ===
EXEC sysaux_spm_admin_pkg.run_all(p_include_awr => 'YES');

-- TEST 5: AWR Only Report (6 months)
PROMPT
PROMPT === TEST 5: AWR Only Report (6 months) ===
EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 6, p_mode => 'REPORT_ONLY');

-- TEST 6: AWR Only Report (1 month)
PROMPT
PROMPT === TEST 6: AWR Only Report (1 month) ===
EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 1, p_mode => 'REPORT_ONLY');

-- TEST 7: SPM Management Report
PROMPT
PROMPT === TEST 7: SPM Management Report ===
EXEC sysaux_spm_admin_pkg.mgmt(p_mode => 'REPORT');

-- TEST 8: AWR Policy Report (Report Only)
PROMPT
PROMPT === TEST 8: AWR Policy Report ===
EXEC sysaux_spm_admin_pkg.set_awr_policy;

-- ============================================================
-- SECTION 5: CHECK LOG TABLE
-- ============================================================
PROMPT
PROMPT === Log Table (Last 10 entries) ===
SELECT REPORT_ID, 
       TO_CHAR(REPORT_DATE, 'YYYY-MM-DD HH24:MI') AS REPORT_DATE,
       BASELINES_BEFORE, 
       BASELINES_AFTER, 
       ROUND(NVL(SPACE_BEFORE_MB, 0), 4) AS SPACE_GB,
       NVL(AWR_OBJ_COUNT, 0) AS AWR_SNAPS,
       DETAIL_LEVEL
FROM SYSAUX_SPM_REPORT_LOG
ORDER BY REPORT_DATE DESC
FETCH FIRST 10 ROWS ONLY;

PROMPT
PROMPT === Safe Tests Complete ===

-- ============================================================
-- SECTION 6: DESTRUCTIVE COMMANDS (COMMENTED FOR SAFETY)
-- ============================================================
-- CAUTION: These commands DELETE data or SHRINK tables!
-- Uncomment and run individually AFTER reviewing reports.
-- ============================================================

-- SPM: Drop unused baselines
-- EXEC sysaux_spm_admin_pkg.run_all(p_cleanup_mode => 'DROP_ONLY');

-- SPM: Drop + Shrink
-- EXEC sysaux_spm_admin_pkg.run_all(p_cleanup_mode => 'DROP_AND_SHRINK');

-- AWR: Purge only (delete data)
-- EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 6, p_mode => 'PURGE');

-- AWR: Purge + Shrink (delete + reclaim space)
-- EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 6, p_mode => 'PURGE_AND_SHRINK');

-- FULL: SPM + AWR cleanup with shrink
-- BEGIN
--   sysaux_spm_admin_pkg.run_all(
--     p_cleanup_mode       => 'DROP_AND_SHRINK',
--     p_include_awr        => 'YES',
--     p_awr_months_to_keep => 6,
--     p_awr_mode           => 'PURGE_AND_SHRINK'
--   );
-- END;
-- /



-- Adjust SPM retention to 6 months (26 weeks)
-- EXEC sysaux_spm_admin_pkg.mgmt(p_mode => 'ADJUST', p_retention_weeks => 26);

-- AWR: Set retention policy to 6 months (180 days)
-- EXEC sysaux_spm_admin_pkg.set_awr_policy(p_retention_days => 180, p_mode => 'APPLY');

-- AWR: Set retention to 3 months with 30-minute snapshot interval
-- EXEC sysaux_spm_admin_pkg.set_awr_policy(p_retention_days => 90, p_interval_minutes => 30, p_mode => 'APPLY');