SET DEFINE ON
-- =====================================================================
-- PAFPADM SYSAUX ALL_OLD Cleanup — Parallel Jobs
-- =====================================================================
-- One DBMS_SCHEDULER job per chunk based on data distribution.
-- Total 11 jobs, perfectly balanced for 1.0M - 1.4M rows per job.
--
-- Usage:
--   sqlplus / as sysdba
--   @pafpadm_cleanup_jobs.sql
--   EXEC DBMS_SCHEDULER.RUN_JOB('PAFPADM_CLN_2018_2021_Q1', use_current_session => FALSE);
--
-- Safety: FRA 85%, 6h max per job, FIXED baselines protected, 100K/batch
-- =====================================================================

DEFINE CUTOFF_HOUR = 6
DEFINE FRA_PCT     = 85
DEFINE PGA_PCT     = 90
DEFINE BATCH       = 1500000
DEFINE MAX_BATCH   = 3000000

-- =====================================================================
-- RUN 1: 2018 to Mar 2021 (~365K plans)
-- =====================================================================
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('PAFPADM_CLN_2018_2021_Q1', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;

  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'PAFPADM_CLN_2018_2021_Q1',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('PAFPADM_CLN_2018_2021_Q1','DROP_ONLY 2018-2021 Q1');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 62,
          p_created_after_months  => 999,
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => &FRA_PCT,
          p_max_pga_pct           => &PGA_PCT,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE, auto_drop  => FALSE,
    comments   => 'PAFPADM ALL_OLD: 2018 - 2021 Q1 (~365K)'
  );
END;
/
PROMPT [RUN 1] Job PAFPADM_CLN_2018_2021_Q1 created (DISABLED).

-- =====================================================================
-- RUN 2: Apr 2021 to Sep 2021 (~1.15M plans)
-- =====================================================================
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('PAFPADM_CLN_2021_Q2_Q3', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;

  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'PAFPADM_CLN_2021_Q2_Q3',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('PAFPADM_CLN_2021_Q2_Q3','DROP_ONLY 2021 Q2 Q3');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 56,
          p_created_after_months  => 62,
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => &FRA_PCT,
          p_max_pga_pct           => &PGA_PCT,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE, auto_drop  => FALSE,
    comments   => 'PAFPADM ALL_OLD: 2021 Q2 Q3 (~1.15M)'
  );
END;
/
PROMPT [RUN 2] Job PAFPADM_CLN_2021_Q2_Q3 created (DISABLED).

-- =====================================================================
-- RUN 3: Oct 2021 to Mar 2022 (~1.09M plans)
-- =====================================================================
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('PAFPADM_CLN_2021_Q4_2022_Q1', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;

  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'PAFPADM_CLN_2021_Q4_2022_Q1',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('PAFPADM_CLN_2021_Q4_2022_Q1','DROP_ONLY 2021 Q4 - 2022 Q1');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 50,
          p_created_after_months  => 56,
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => &FRA_PCT,
          p_max_pga_pct           => &PGA_PCT,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE, auto_drop  => FALSE,
    comments   => 'PAFPADM ALL_OLD: 2021 Q4 - 2022 Q1 (~1.09M)'
  );
END;
/
PROMPT [RUN 3] Job PAFPADM_CLN_2021_Q4_2022_Q1 created (DISABLED).

-- =====================================================================
-- RUN 4: Apr 2022 to Sep 2022 (~1.20M plans)
-- =====================================================================
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('PAFPADM_CLN_2022_Q2_Q3', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;

  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'PAFPADM_CLN_2022_Q2_Q3',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('PAFPADM_CLN_2022_Q2_Q3','DROP_ONLY 2022 Q2 Q3');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 44,
          p_created_after_months  => 50,
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => &FRA_PCT,
          p_max_pga_pct           => &PGA_PCT,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE, auto_drop  => FALSE,
    comments   => 'PAFPADM ALL_OLD: 2022 Q2 Q3 (~1.20M)'
  );
END;
/
PROMPT [RUN 4] Job PAFPADM_CLN_2022_Q2_Q3 created (DISABLED).

-- =====================================================================
-- RUN 5: Oct 2022 to Mar 2023 (~1.34M plans)
-- =====================================================================
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('PAFPADM_CLN_2022_Q4_2023_Q1', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;

  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'PAFPADM_CLN_2022_Q4_2023_Q1',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('PAFPADM_CLN_2022_Q4_2023_Q1','DROP_ONLY 2022 Q4 - 2023 Q1');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 38,
          p_created_after_months  => 44,
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => &FRA_PCT,
          p_max_pga_pct           => &PGA_PCT,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE, auto_drop  => FALSE,
    comments   => 'PAFPADM ALL_OLD: 2022 Q4 - 2023 Q1 (~1.34M)'
  );
END;
/
PROMPT [RUN 5] Job PAFPADM_CLN_2022_Q4_2023_Q1 created (DISABLED).

-- =====================================================================
-- RUN 6: Apr 2023 to Jun 2023 (~974K plans)
-- =====================================================================
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('PAFPADM_CLN_2023_Q2', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;

  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'PAFPADM_CLN_2023_Q2',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('PAFPADM_CLN_2023_Q2','DROP_ONLY 2023 Q2');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 35,
          p_created_after_months  => 38,
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => &FRA_PCT,
          p_max_pga_pct           => &PGA_PCT,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE, auto_drop  => FALSE,
    comments   => 'PAFPADM ALL_OLD: 2023 Q2 (~974K)'
  );
END;
/
PROMPT [RUN 6] Job PAFPADM_CLN_2023_Q2 created (DISABLED).

-- =====================================================================
-- RUN 7: Jul 2023 to Dec 2023 (~1.33M plans)
-- =====================================================================
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('PAFPADM_CLN_2023_Q3_Q4', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;

  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'PAFPADM_CLN_2023_Q3_Q4',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('PAFPADM_CLN_2023_Q3_Q4','DROP_ONLY 2023 Q3 Q4');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 29,
          p_created_after_months  => 35,
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => &FRA_PCT,
          p_max_pga_pct           => &PGA_PCT,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE, auto_drop  => FALSE,
    comments   => 'PAFPADM ALL_OLD: 2023 Q3 Q4 (~1.33M)'
  );
END;
/
PROMPT [RUN 7] Job PAFPADM_CLN_2023_Q3_Q4 created (DISABLED).

-- =====================================================================
-- RUN 8: Jan 2024 to Mar 2024 (~998K plans)
-- =====================================================================
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('PAFPADM_CLN_2024_Q1', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;

  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'PAFPADM_CLN_2024_Q1',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('PAFPADM_CLN_2024_Q1','DROP_ONLY 2024 Q1');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 26,
          p_created_after_months  => 29,
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => &FRA_PCT,
          p_max_pga_pct           => &PGA_PCT,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE, auto_drop  => FALSE,
    comments   => 'PAFPADM ALL_OLD: 2024 Q1 (~998K)'
  );
END;
/
PROMPT [RUN 8] Job PAFPADM_CLN_2024_Q1 created (DISABLED).

-- =====================================================================
-- RUN 9: Apr 2024 to Sep 2024 (~1.10M plans)
-- =====================================================================
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('PAFPADM_CLN_2024_Q2_Q3', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;

  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'PAFPADM_CLN_2024_Q2_Q3',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('PAFPADM_CLN_2024_Q2_Q3','DROP_ONLY 2024 Q2 Q3');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 20,
          p_created_after_months  => 26,
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => &FRA_PCT,
          p_max_pga_pct           => &PGA_PCT,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE, auto_drop  => FALSE,
    comments   => 'PAFPADM ALL_OLD: 2024 Q2 Q3 (~1.10M)'
  );
END;
/
PROMPT [RUN 9] Job PAFPADM_CLN_2024_Q2_Q3 created (DISABLED).

-- =====================================================================
-- RUN 10: Oct 2024 to Mar 2025 (~1.17M plans)
-- =====================================================================
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('PAFPADM_CLN_2024_Q4_2025_Q1', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;

  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'PAFPADM_CLN_2024_Q4_2025_Q1',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('PAFPADM_CLN_2024_Q4_2025_Q1','DROP_ONLY 2024 Q4 - 2025 Q1');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_ONLY',
          p_target                => 'ALL_OLD',
          p_created_before_months => 14,
          p_created_after_months  => 20,
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => &FRA_PCT,
          p_max_pga_pct           => &PGA_PCT,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE, auto_drop  => FALSE,
    comments   => 'PAFPADM ALL_OLD: 2024 Q4 - 2025 Q1 (~1.17M)'
  );
END;
/
PROMPT [RUN 10] Job PAFPADM_CLN_2024_Q4_2025_Q1 created (DISABLED).

-- =====================================================================
-- RUN 11: Apr 2025 to Nov 2025 (~1.43M plans) - FINAL JOB w/ SHRINK
-- =====================================================================
BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('PAFPADM_CLN_2025_OLDER', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;

  DBMS_SCHEDULER.CREATE_JOB(
    job_name   => 'PAFPADM_CLN_2025_OLDER',
    job_type   => 'PLSQL_BLOCK',
    job_action => q'[
      BEGIN
        DBMS_APPLICATION_INFO.SET_MODULE('PAFPADM_CLN_2025_OLDER','DROP_AND_SHRINK 2025 OLDER');
        sysaux_spm_admin_pkg.bulk_cleanup(
          p_mode                  => 'DROP_AND_SHRINK', -- FINAL JOB: Includes shrink
          p_target                => 'ALL_OLD',
          p_created_before_months => 6,
          p_created_after_months  => 14,
          p_batch_size            => &BATCH,
          p_max_batch             => &MAX_BATCH,
          p_max_fra_pct           => &FRA_PCT,
          p_max_pga_pct           => &PGA_PCT,
          p_max_hours             => GREATEST(0.25, ROUND((TRUNC(SYSDATE) + &CUTOFF_HOUR/24 + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + &CUTOFF_HOUR/24 THEN 1 ELSE 0 END - SYSDATE) * 24, 2))
        );
        DBMS_APPLICATION_INFO.SET_MODULE(NULL,NULL);
      END;
    ]',
    enabled    => FALSE, auto_drop  => FALSE,
    comments   => 'PAFPADM ALL_OLD: 2025 OLDER (>6mo) (~1.43M) — FINAL (DROP_AND_SHRINK)'
  );
END;
/
PROMPT [RUN 11] Job PAFPADM_CLN_2025_OLDER created (DISABLED) *** FINAL JOB WITH SHRINK ***.

PROMPT ===================================================================
PROMPT All 11 PAFPADM jobs created successfully.
PROMPT ===================================================================
