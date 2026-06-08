-- =====================================================================
-- PAFPADM SYSAUX Cleanup — Window 1 (Parallel Execution)
-- =====================================================================
-- This script launches the first 6 cleanup jobs in parallel.
-- Each job has a strict cutoff limit of 6:00 AM server time (default).
--
-- Usage:
--   sqlplus / as sysdba
--   @pafpadm_window1_run.sql
--
-- Monitor (separate session):
--   @pafpadm_monitor.sql (You can reuse the same monitor script!)
-- =====================================================================

PROMPT
PROMPT ================================================================
PROMPT  PAFPADM WINDOW 1 -- PARALLEL EXECUTION (6 JOBS)
PROMPT ================================================================
PROMPT

-- Launch Job 1
EXEC DBMS_SCHEDULER.RUN_JOB('PAFPADM_CLN_2018_2021_Q1', use_current_session => FALSE);
PROMPT [STARTED] PAFPADM_CLN_2018_2021_Q1

-- Launch Job 2
EXEC DBMS_SCHEDULER.RUN_JOB('PAFPADM_CLN_2021_Q2_Q3', use_current_session => FALSE);
PROMPT [STARTED] PAFPADM_CLN_2021_Q2_Q3

-- Launch Job 3
EXEC DBMS_SCHEDULER.RUN_JOB('PAFPADM_CLN_2021_Q4_2022_Q1', use_current_session => FALSE);
PROMPT [STARTED] PAFPADM_CLN_2021_Q4_2022_Q1

-- Launch Job 4
EXEC DBMS_SCHEDULER.RUN_JOB('PAFPADM_CLN_2022_Q2_Q3', use_current_session => FALSE);
PROMPT [STARTED] PAFPADM_CLN_2022_Q2_Q3

-- Launch Job 5
EXEC DBMS_SCHEDULER.RUN_JOB('PAFPADM_CLN_2022_Q4_2023_Q1', use_current_session => FALSE);
PROMPT [STARTED] PAFPADM_CLN_2022_Q4_2023_Q1

-- Launch Job 6
EXEC DBMS_SCHEDULER.RUN_JOB('PAFPADM_CLN_2023_Q2', use_current_session => FALSE);
PROMPT [STARTED] PAFPADM_CLN_2023_Q2

PROMPT
PROMPT ================================================================
PROMPT  Window 1 launched. 6 jobs are now running in parallel.
PROMPT
PROMPT  To monitor progress:      @pafpadm_monitor.sql
PROMPT ================================================================
PROMPT
