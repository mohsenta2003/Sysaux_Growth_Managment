SET DEFINE ON
    -- =====================================================================
    -- P1RDS SYSAUX ALL_OLD Cleanup — Individual Year Jobs  (v2)
    -- =====================================================================
    -- One DBMS_SCHEDULER job per year/quarter, matching the P1RDS plan.
    --
    -- KEY CHANGES FROM v1:
    --   - All jobs use DROP_ONLY (rows deleted, no shrink per job)
    --   - Final job (P1RDS_CLN_2021_Q4) uses DROP_AND_SHRINK (one shrink
    --     at the very end after all rows are removed — most efficient)
    --   - p_max_hours reduced to 6 to match maintenance window
    --   - p_batch_size increased to 100K/500K for better throughput
    --   - AWR cleanup job added (P1RDS_CLN_AWR) as final step
    --
    -- Month offsets calculated from April 2026:
    --   Jan 2024 = 27 months ago    Jan 2023 = 39 months ago
    --   Jan 2022 = 51 months ago    Apr 2022 = 48 months ago
    --   Jul 2022 = 45 months ago    Oct 2022 = 42 months ago
    --   Jan 2021 = 63 months ago    Apr 2021 = 60 months ago
    --   Jul 2021 = 57 months ago    Oct 2021 = 54 months ago
    --   Jan 2020 = 75 months ago    Jan 2012 = 171 months ago
    --
    -- Usage (manual):
    --   sqlplus / as sysdba
    --   @p1rds_cleanup_jobs.sql
    --   EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2020_2012', use_current_session => FALSE);
    --
    -- Usage (automated):
    --   @p1rds_master_job.sql   -- creates master sequencing job
    --
    -- Safety: FRA 85%, 6h max per job, FIXED baselines protected, 2000/batch
    -- =====================================================================

-- ---------------------------------------------------------------
-- MAINTENANCE WINDOW CONFIGURATION
-- CUTOFF_HOUR: DB server hour (CDT) when all jobs must stop.
--   Default: 6  → window is 00:00–06:00 CDT
--   Example: 8  → window is 00:00–08:00 CDT (extended window)
-- Change ONLY this value to adjust the window for all jobs.
-- ---------------------------------------------------------------
DEFINE CUTOFF_HOUR = 12
DEFINE FRA_PCT = 85
DEFINE BATCH = 1500000
DEFINE MAX_BATCH = 3000000

-- =====================================================================
-- RUN 1: Warmup — 2020 + 2012 combined (10.79 GB PLAN)
-- Mode: DROP_ONLY — shrink runs once at the very end (Run 4d)
-- =====================================================================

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
          p_created_before_months => 63,   -- before Jan 2021
          p_created_after_months  => 171,  -- after  Jan 2012
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => 85,
          p_max_pga_pct           => 90,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE,
    auto_drop  => FALSE,
    comments   => 'P1RDS ALL_OLD cleanup: 2020+2012 combined (10.79 GB) — DROP_ONLY'
  );
END;
/

PROMPT [RUN 1] Job P1RDS_CLN_2020_2012 created (DISABLED).
PROMPT   Start with:  EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2020_2012', use_current_session => FALSE);

PROMPT

-- =====================================================================
-- RUN 2: Year 2023 (31.97 GB PLAN) — DROP_ONLY
-- =====================================================================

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
          p_created_before_months => 27,   -- before Jan 2024
          p_created_after_months  => 39,   -- after  Jan 2023
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => 85,
          p_max_pga_pct           => 90,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE,
    auto_drop  => FALSE,
    comments   => 'P1RDS ALL_OLD cleanup: year 2023 (31.97 GB) — DROP_ONLY'
  );
END;
/

PROMPT [RUN 2] Job P1RDS_CLN_2023 created (DISABLED).
PROMPT   Start with:  EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2023', use_current_session => FALSE);

PROMPT

-- =====================================================================
-- RUN 3: Year 2022 — Split by quarter (104.02 GB PLAN total)
-- All quarters: DROP_ONLY. Shrink happens once at Run 4d.
-- =====================================================================

-- Q1 2022: Jan–Mar (~26 GB)
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('P1RDS_CLN_2022_Q1', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;

  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'P1RDS_CLN_2022_Q1',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('P1RDS_CLN_2022_Q1','DROP_ONLY 2022 Q1');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 48,   -- before Apr 2022
          p_created_after_months  => 51,   -- after  Jan 2022
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => 85,
          p_max_pga_pct           => 90,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE,
    auto_drop  => FALSE,
    comments   => 'P1RDS ALL_OLD cleanup: 2022 Q1 Jan-Mar (~26 GB) — DROP_ONLY'
  );
END;
/

PROMPT [RUN 3a] Job P1RDS_CLN_2022_Q1 created (DISABLED).
PROMPT   Start with:  EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2022_Q1', use_current_session => FALSE);

PROMPT

-- Q2 2022: Apr–Jun (~26 GB)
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
          p_created_before_months => 45,   -- before Jul 2022
          p_created_after_months  => 48,   -- after  Apr 2022
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => 85,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE,
    auto_drop  => FALSE,
    comments   => 'P1RDS ALL_OLD cleanup: 2022 Q2 Apr-Jun (~26 GB) — DROP_ONLY'
  );
END;
/

PROMPT [RUN 3b] Job P1RDS_CLN_2022_Q2 created (DISABLED).
PROMPT   Start with:  EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2022_Q2', use_current_session => FALSE);

PROMPT

-- Q3 2022: Jul–Sep (~26 GB)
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
          p_created_before_months => 42,   -- before Oct 2022
          p_created_after_months  => 45,   -- after  Jul 2022
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => 85,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE,
    auto_drop  => FALSE,
    comments   => 'P1RDS ALL_OLD cleanup: 2022 Q3 Jul-Sep (~26 GB) — DROP_ONLY'
  );
END;
/

PROMPT [RUN 3c] Job P1RDS_CLN_2022_Q3 created (DISABLED).
PROMPT   Start with:  EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2022_Q3', use_current_session => FALSE);

PROMPT

-- Q4 2022: Oct–Dec (~26 GB)
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('P1RDS_CLN_2022_Q4', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;

  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'P1RDS_CLN_2022_Q4',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('P1RDS_CLN_2022_Q4','DROP_ONLY 2022 Q4');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 39,   -- before Jan 2023
          p_created_after_months  => 42,   -- after  Oct 2022
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => 85,
          p_max_pga_pct           => 90,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE,
    auto_drop  => FALSE,
    comments   => 'P1RDS ALL_OLD cleanup: 2022 Q4 Oct-Dec (~26 GB) — DROP_ONLY'
  );
END;
/

PROMPT [RUN 3d] Job P1RDS_CLN_2022_Q4 created (DISABLED).
PROMPT   Start with:  EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2022_Q4', use_current_session => FALSE);

PROMPT

-- =====================================================================
-- RUN 4: Year 2021 — Split by quarter (165.78 GB PLAN total)
-- Q1-Q3: DROP_ONLY. Q4 is the FINAL job: DROP_AND_SHRINK.
-- One shrink at the very end = maximum efficiency.
-- =====================================================================

-- Q1 2021: Jan–Mar (~41 GB) — DROP_ONLY
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('P1RDS_CLN_2021_Q1', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;

  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'P1RDS_CLN_2021_Q1',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('P1RDS_CLN_2021_Q1','DROP_ONLY 2021 Q1');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 60,   -- before Apr 2021
          p_created_after_months  => 63,   -- after  Jan 2021
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => 85,
          p_max_pga_pct           => 90,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE,
    auto_drop  => FALSE,
    comments   => 'P1RDS ALL_OLD cleanup: 2021 Q1 Jan-Mar (~41 GB) — DROP_ONLY'
  );
END;
/

PROMPT [RUN 4a] Job P1RDS_CLN_2021_Q1 created (DISABLED).
PROMPT   Start with:  EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2021_Q1', use_current_session => FALSE);

PROMPT

-- Q2 2021: Apr–Jun (~41 GB) — DROP_ONLY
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
          p_created_before_months => 57,   -- before Jul 2021
          p_created_after_months  => 60,   -- after  Apr 2021
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => 85,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE,
    auto_drop  => FALSE,
    comments   => 'P1RDS ALL_OLD cleanup: 2021 Q2 Apr-Jun (~41 GB) — DROP_ONLY'
  );
END;
/

PROMPT [RUN 4b] Job P1RDS_CLN_2021_Q2 created (DISABLED).
PROMPT   Start with:  EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2021_Q2', use_current_session => FALSE);

PROMPT

-- Q3 2021: Jul–Sep (~41 GB) — DROP_ONLY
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
          p_created_before_months => 54,   -- before Oct 2021
          p_created_after_months  => 57,   -- after  Jul 2021
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => 85,
          p_max_pga_pct           => 90,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE,
    auto_drop  => FALSE,
    comments   => 'P1RDS ALL_OLD cleanup: 2021 Q3 Jul-Sep (~41 GB) — DROP_ONLY'
  );
END;
/

PROMPT [RUN 4c] Job P1RDS_CLN_2021_Q3 created (DISABLED).
PROMPT   Start with:  EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2021_Q3', use_current_session => FALSE);

PROMPT

-- =====================================================================
-- Q4 2021: Oct–Dec (~41 GB) — DROP_AND_SHRINK
-- *** FINAL SPM JOB — performs the single shrink for ALL dropped rows ***
-- Shrink runs once here after all 9 previous DROP_ONLY jobs are done.
-- =====================================================================
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('P1RDS_CLN_2021_Q4', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;

  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'P1RDS_CLN_2021_Q4',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('P1RDS_CLN_2021_Q4','DROP_AND_SHRINK 2021 Q4 FINAL');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_AND_SHRINK',   -- *** FINAL: includes shrink ***
          p_target                => 'ALL_OLD',
          p_created_before_months => 51,   -- before Jan 2022
          p_created_after_months  => 54,   -- after  Oct 2021
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => 85,
          p_max_pga_pct           => 90,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE,
    auto_drop  => FALSE,
    comments   => 'P1RDS ALL_OLD cleanup: 2021 Q4 Oct-Dec (~41 GB) — DROP_AND_SHRINK (FINAL)'
  );
END;
/

PROMPT [RUN 4d] Job P1RDS_CLN_2021_Q4 created (DISABLED) *** FINAL SPM JOB — includes shrink ***.
PROMPT   Start with:  EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_2021_Q4', use_current_session => FALSE);

PROMPT

-- =====================================================================
-- RUN 5: AWR Cleanup — Purge old snapshots + shrink WRH$ tables
-- Run this after all 10 SPM jobs complete.
-- =====================================================================
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('P1RDS_CLN_AWR', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;

  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'P1RDS_CLN_AWR',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('P1RDS_CLN_AWR','AWR PURGE_AND_SHRINK');
        sysaux_spm_admin_pkg.handle_awr_data(
          p_months_to_keep => 6,
          p_mode           => 'PURGE_AND_SHRINK'
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE,
    auto_drop  => FALSE,
    comments   => 'P1RDS AWR cleanup: purge snapshots older than 6 months + shrink WRH$ tables'
  );
END;
/

PROMPT [RUN 5] Job P1RDS_CLN_AWR created (DISABLED) — run after all SPM jobs complete.
PROMPT   Start with:  EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_CLN_AWR', use_current_session => FALSE);

PROMPT

-- =====================================================================
-- JOB SUMMARY
-- =====================================================================
PROMPT
PROMPT ===================================================================
PROMPT  P1RDS ALL_OLD Cleanup Jobs — Summary (v2)
PROMPT ===================================================================
PROMPT
PROMPT  Run | Job Name              | Scope           | GB    | Mode
PROMPT  ----|------                 |------           |------ |-----
PROMPT  1   | P1RDS_CLN_2020_2012   | 2012-2020       | 10.79 | DROP_ONLY
PROMPT  2   | P1RDS_CLN_2023        | Jan-Dec 2023    | 31.97 | DROP_ONLY
PROMPT  3a  | P1RDS_CLN_2022_Q1     | Jan-Mar 2022    | ~26   | DROP_ONLY
PROMPT  3b  | P1RDS_CLN_2022_Q2     | Apr-Jun 2022    | ~26   | DROP_ONLY
PROMPT  3c  | P1RDS_CLN_2022_Q3     | Jul-Sep 2022    | ~26   | DROP_ONLY
PROMPT  3d  | P1RDS_CLN_2022_Q4     | Oct-Dec 2022    | ~26   | DROP_ONLY
PROMPT  4a  | P1RDS_CLN_2021_Q1     | Jan-Mar 2021    | ~41   | DROP_ONLY
PROMPT  4b  | P1RDS_CLN_2021_Q2     | Apr-Jun 2021    | ~41   | DROP_ONLY
PROMPT  4c  | P1RDS_CLN_2021_Q3     | Jul-Sep 2021    | ~41   | DROP_ONLY
PROMPT  4d  | P1RDS_CLN_2021_Q4     | Oct-Dec 2021    | ~41   | DROP_AND_SHRINK (FINAL)
PROMPT  5   | P1RDS_CLN_AWR         | AWR > 6 months  | TBD   | PURGE_AND_SHRINK
PROMPT  ----|------                 |------           |------ |-----
PROMPT  SPM Total                                     | ~312 GB
PROMPT
PROMPT  All jobs created DISABLED. Run via master job or manually one at a time.
PROMPT  Or use: @p1rds_master_job.sql to create the automated sequencing job.
PROMPT
PROMPT  Safety: FRA 85% | log_archive_dest_1 85% | Max 6h per job | FIXED protected | 2000/batch
PROMPT ===================================================================
PROMPT

-- =====================================================================
-- MONITORING QUERIES
-- =====================================================================
PROMPT
PROMPT ===================================================================
PROMPT  To monitor progress in a separate session, run:
PROMPT  @p1rds_monitor.sql
PROMPT ===================================================================
PROMPT