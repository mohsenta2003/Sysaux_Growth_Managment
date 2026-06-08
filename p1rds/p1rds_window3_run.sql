-- =====================================================================
-- P1RDS SYSAUX Cleanup — Phase 3 (Window 3) — WEEKEND EXTENDED RUN
-- =====================================================================
-- Use this script for a 12-hour extended weekend window.
--
-- ADJUST CUTOFF_HOUR based on your start time:
--   Start 09:00 → CUTOFF_HOUR = 21   (stops 21:00, ~12 hours)
--   Start 10:00 → CUTOFF_HOUR = 22   (stops 22:00, ~12 hours)
--   Start 08:00 → CUTOFF_HOUR = 20   (stops 20:00, ~12 hours)
--
-- WHAT THIS DOES:
--   1. Recreates 6 incomplete sub-jobs with 12-hour cutoff
--      (4 SUCCEEDED jobs are auto-skipped by master job)
--   2. Recreates master scheduler job with new cutoff
--   3. Launches master job — all 6 sub-jobs run in parallel
--
-- Usage:
--   sqlplus / as sysdba
--   @p1rds_window3_run.sql
--
-- Monitor (separate session):
--   @p1rds_monitor.sql
--
-- Emergency stop:
--   EXEC DBMS_SCHEDULER.STOP_JOB('P1RDS_MASTER_CLEANUP', force => TRUE);
-- =====================================================================

SET DEFINE ON

-- ---------------------------------------------------------------
-- CONFIGURATION — Only change CUTOFF_HOUR
-- ---------------------------------------------------------------

DEFINE CUTOFF_HOUR = 12      -- DB server time (24h) to stop all jobs
DEFINE FRA_PCT     = 85      -- FRA safety threshold (%)
DEFINE BATCH       = 1500000  -- Handles per batch
DEFINE MAX_BATCH   = 3000000  -- Safety cap on batches per job

PROMPT
PROMPT ================================================================
PROMPT  P1RDS PHASE 3 -- WEEKEND EXTENDED WINDOW (cutoff &CUTOFF_HOUR:00)
PROMPT  Jobs skipped (already SUCCEEDED): 2021_Q1, 2021_Q4, 2022_Q1, 2022_Q4
PROMPT  Jobs running: 2020_2012, 2021_Q2, 2021_Q3, 2022_Q2, 2022_Q3, 2023
PROMPT ================================================================
PROMPT

-- =====================================================================
-- STEP 1: Recreate the 6 INCOMPLETE sub-jobs with 12-hour cutoff
-- =====================================================================

-- [1/6] P1RDS_CLN_2020_2012  (2012–2020, largest remaining)
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('P1RDS_CLN_2020_2012', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;
  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'P1RDS_CLN_2020_2012',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('P1RDS_CLN_2020_2012','DROP_ONLY 2012-2020');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 63,
          p_created_after_months  => 171,
          p_batch_size            => ]' || '&BATCH' || q'[,
          p_max_batch             => ]' || '&MAX_BATCH' || q'[,
          p_max_fra_pct           => ]' || '&FRA_PCT' || q'[,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + ]' || '&CUTOFF_HOUR' || q'[/24
                                    + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + ]' || '&CUTOFF_HOUR' || q'[/24 THEN 1 ELSE 0 END
                                    - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled   => FALSE, auto_drop => FALSE,
    comments  => 'P1RDS Phase 3: 2020+2012 DROP_ONLY'
  );
END;
/
PROMPT [1/6] P1RDS_CLN_2020_2012 created.

-- [2/6] P1RDS_CLN_2023  (year 2023)
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('P1RDS_CLN_2023', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;
  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'P1RDS_CLN_2023',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('P1RDS_CLN_2023','DROP_ONLY year 2023');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 27,
          p_created_after_months  => 39,
          p_batch_size            => ]' || '&BATCH' || q'[,
          p_max_batch             => ]' || '&MAX_BATCH' || q'[,
          p_max_fra_pct           => ]' || '&FRA_PCT' || q'[,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + ]' || '&CUTOFF_HOUR' || q'[/24
                                    + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + ]' || '&CUTOFF_HOUR' || q'[/24 THEN 1 ELSE 0 END
                                    - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled   => FALSE, auto_drop => FALSE,
    comments  => 'P1RDS Phase 3: 2023 DROP_ONLY'
  );
END;
/
PROMPT [2/6] P1RDS_CLN_2023 created.

-- [3/6] P1RDS_CLN_2022_Q2  (Apr–Jun 2022)
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('P1RDS_CLN_2022_Q2', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;
  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'P1RDS_CLN_2022_Q2',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('P1RDS_CLN_2022_Q2','DROP_ONLY 2022 Q2');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 45,
          p_created_after_months  => 48,
          p_batch_size            => ]' || '&BATCH' || q'[,
          p_max_batch             => ]' || '&MAX_BATCH' || q'[,
          p_max_fra_pct           => ]' || '&FRA_PCT' || q'[,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + ]' || '&CUTOFF_HOUR' || q'[/24
                                    + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + ]' || '&CUTOFF_HOUR' || q'[/24 THEN 1 ELSE 0 END
                                    - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled   => FALSE, auto_drop => FALSE,
    comments  => 'P1RDS Phase 3: 2022 Q2 DROP_ONLY'
  );
END;
/
PROMPT [3/6] P1RDS_CLN_2022_Q2 created.

-- [4/6] P1RDS_CLN_2022_Q3  (Jul–Sep 2022)
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('P1RDS_CLN_2022_Q3', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;
  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'P1RDS_CLN_2022_Q3',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('P1RDS_CLN_2022_Q3','DROP_ONLY 2022 Q3');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 42,
          p_created_after_months  => 45,
          p_batch_size            => ]' || '&BATCH' || q'[,
          p_max_batch             => ]' || '&MAX_BATCH' || q'[,
          p_max_fra_pct           => ]' || '&FRA_PCT' || q'[,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + ]' || '&CUTOFF_HOUR' || q'[/24
                                    + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + ]' || '&CUTOFF_HOUR' || q'[/24 THEN 1 ELSE 0 END
                                    - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled   => FALSE, auto_drop => FALSE,
    comments  => 'P1RDS Phase 3: 2022 Q3 DROP_ONLY'
  );
END;
/
PROMPT [4/6] P1RDS_CLN_2022_Q3 created.

-- [5/6] P1RDS_CLN_2021_Q2  (Apr–Jun 2021)
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('P1RDS_CLN_2021_Q2', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;
  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'P1RDS_CLN_2021_Q2',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('P1RDS_CLN_2021_Q2','DROP_ONLY 2021 Q2');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 57,
          p_created_after_months  => 60,
          p_batch_size            => ]' || '&BATCH' || q'[,
          p_max_batch             => ]' || '&MAX_BATCH' || q'[,
          p_max_fra_pct           => ]' || '&FRA_PCT' || q'[,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + ]' || '&CUTOFF_HOUR' || q'[/24
                                    + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + ]' || '&CUTOFF_HOUR' || q'[/24 THEN 1 ELSE 0 END
                                    - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled   => FALSE, auto_drop => FALSE,
    comments  => 'P1RDS Phase 3: 2021 Q2 DROP_ONLY'
  );
END;
/
PROMPT [5/6] P1RDS_CLN_2021_Q2 created.

-- [6/6] P1RDS_CLN_2021_Q3  (Jul–Sep 2021)
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('P1RDS_CLN_2021_Q3', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;
  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'P1RDS_CLN_2021_Q3',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('P1RDS_CLN_2021_Q3','DROP_ONLY 2021 Q3');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 54,
          p_created_after_months  => 57,
          p_batch_size            => ]' || '&BATCH' || q'[,
          p_max_batch             => ]' || '&MAX_BATCH' || q'[,
          p_max_fra_pct           => ]' || '&FRA_PCT' || q'[,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + ]' || '&CUTOFF_HOUR' || q'[/24
                                    + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + ]' || '&CUTOFF_HOUR' || q'[/24 THEN 1 ELSE 0 END
                                    - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled   => FALSE, auto_drop => FALSE,
    comments  => 'P1RDS Phase 3: 2021 Q3 DROP_ONLY'
  );
END;
/
PROMPT [6/6] P1RDS_CLN_2021_Q3 created.

-- =====================================================================
-- STEP 2: Recreate master scheduler job with new cutoff
--         (The stored procedure p1rds_run_master_cleanup already exists
--          and takes p_cutoff_hour as parameter — no need to recreate it)
-- =====================================================================
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('P1RDS_MASTER_CLEANUP', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;

  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'P1RDS_MASTER_CLEANUP',
    job_type   => 'PLSQL_BLOCK',
    job_action => 'BEGIN p1rds_run_master_cleanup(p_cutoff_hour => &CUTOFF_HOUR); END;',
    enabled    => FALSE,
    auto_drop  => FALSE,
    comments   => 'P1RDS Phase 3 master job — cutoff &CUTOFF_HOUR:00'
  );
END;
/
PROMPT [STEP 2] P1RDS_MASTER_CLEANUP recreated with cutoff &CUTOFF_HOUR:00.

-- =====================================================================
-- STEP 3: Launch master job (starts all 6 sub-jobs in parallel)
-- =====================================================================
PROMPT PROMPT [STEP 3] Launching P1RDS_MASTER_CLEANUP... PROMPT

EXEC DBMS_SCHEDULER.RUN_JOB (
    'P1RDS_MASTER_CLEANUP',
    use_current_session = > FALSE
);

PROMPT
PROMPT ================================================================
PROMPT  Phase 3 launched. Window: now → &CUTOFF_HOUR:00 DB server time
PROMPT
PROMPT  6 jobs running in parallel:
PROMPT    P1RDS_CLN_2020_2012  (2012-2020, largest remaining ~1.7M done)
PROMPT    P1RDS_CLN_2022_Q2    (Apr-Jun 2022, ~2.0M done)
PROMPT    P1RDS_CLN_2023       (year 2023, ~1.0M done)
PROMPT    P1RDS_CLN_2022_Q3    (Jul-Sep 2022, ~700K done)
PROMPT    P1RDS_CLN_2021_Q2    (Apr-Jun 2021, ~400K done)
PROMPT    P1RDS_CLN_2021_Q3    (Jul-Sep 2021, ~200K done)
PROMPT
PROMPT  4 jobs AUTO-SKIPPED (already SUCCEEDED):
PROMPT    P1RDS_CLN_2021_Q1, P1RDS_CLN_2021_Q4
PROMPT    P1RDS_CLN_2022_Q1, P1RDS_CLN_2022_Q4
PROMPT
PROMPT  Expected rate: ~1.5M plans/hour (6 jobs x 255K/hr each)
PROMPT  Expected this window: ~18M plans dropped
PROMPT
PROMPT  To monitor:      @p1rds_monitor.sql
PROMPT  To stop early:   EXEC DBMS_SCHEDULER.STOP_JOB('P1RDS_MASTER_CLEANUP', force => TRUE);

PROMPT = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = PROMPT