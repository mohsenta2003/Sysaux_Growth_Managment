-- =====================================================================
-- P1RDS SYSAUX Cleanup -- Window 2 Orchestration Script
-- Run as SYSDBA at the START of the maintenance window
-- Usage:  @p1rds_window2_run.sql
-- Output: /home/oracle/mohsen/v1.0/p1rds_window2_run_<timestamp>.log
--
-- CUTOFF_HOUR: DB server hour (CDT) when jobs stop. Default 6 = 06:00 CDT.
--   Change here to match your maintenance window (e.g., 8 for 08:00 CDT).
--   Sub-jobs must be redeployed with the same value via @p1rds_cleanup_jobs.sql
--
-- This script will:
--   [1] Capture pre-run baseline (SPM report, job status, storage)
--   [2] Launch the master cleanup job (async, auto-stops at CUTOFF_HOUR CDT)
--   [3] Print monitoring and post-window instructions
-- =====================================================================

DEFINE CUTOFF_HOUR = 6

SET SERVEROUTPUT ON SIZE UNLIMITED
SET LINESIZE 220
SET PAGESIZE 60
SET FEEDBACK OFF
SET VERIFY   OFF
SET ECHO     OFF
SET TRIMOUT  ON
SET TRIMSPOOL ON

-- Build timestamped spool filename
COLUMN spool_file NEW_VALUE spool_file NOPRINT
SELECT '/home/oracle/mohsen/v1.0/p1rds_window2_run_'
       || TO_CHAR(SYSDATE,'YYYYMMDD_HH24MI') || '.log' AS spool_file
FROM DUAL;

SPOOL &spool_file

PROMPT ============================================================
PROMPT  P1RDS SYSAUX CLEANUP -- WINDOW 2 EXECUTION
PROMPT  Started: &_DATE
PROMPT  Log:     &spool_file
PROMPT ============================================================

-- =====================================================================
-- SECTION A: PRE-RUN BASELINE
-- =====================================================================
PROMPT
PROMPT ============================================================
PROMPT  [A] PRE-RUN BASELINE
PROMPT ============================================================

-- A1: SPM full report (baseline snapshot — also written to report log)
PROMPT
PROMPT --- A1. SPM Report (pre-run) ---
EXEC sysaux_spm_admin_pkg.report_all(p_detail_level => 'SUMMARY');

-- A2: Sub-job status — which jobs are already SUCCEEDED (will be skipped)
PROMPT
PROMPT --- A2. Scheduler Job Status (pre-run) ---

COLUMN job_name  FORMAT A28   HEADING 'Job'
COLUMN state     FORMAT A12   HEADING 'State'
COLUMN enabled   FORMAT A8    HEADING 'Enabled'
COLUMN last_run  FORMAT A16   HEADING 'Last Run'
COLUMN last_stat FORMAT A10   HEADING 'Last Status'

SELECT j.job_name,
       j.state,
       j.enabled,
       TO_CHAR(d.actual_start_date, 'MM/DD HH24:MI') AS last_run,
       d.status                                        AS last_stat
FROM   dba_scheduler_jobs j
LEFT JOIN (
       SELECT job_name, actual_start_date, status,
              ROW_NUMBER() OVER (PARTITION BY job_name ORDER BY actual_start_date DESC) AS rn
       FROM   dba_scheduler_job_run_details
       WHERE  job_name LIKE 'P1RDS%'
) d ON d.job_name = j.job_name AND d.rn = 1
WHERE  j.job_name LIKE 'P1RDS%'
ORDER BY j.job_name;

-- A3: Storage health (pre-run)
PROMPT
PROMPT --- A3. Storage Health (pre-run) ---

COLUMN metric FORMAT A35  HEADING 'Metric'
COLUMN value  FORMAT A50  HEADING 'Value'

SELECT 'FRA Usage' AS metric,
       ROUND(space_used*100/NULLIF(space_limit,0),1) || '%  (' ||
       ROUND(space_used/1073741824,1) || ' / ' ||
       ROUND(space_limit/1073741824,0) || ' GB)' AS value
FROM   v$recovery_file_dest
UNION ALL
SELECT 'Archive Dest1 Status',
       status || CASE WHEN error IS NOT NULL THEN '  Error: '||error ELSE '  [OK]' END
FROM   v$archive_dest
WHERE  dest_id = 1
UNION ALL
SELECT 'Archive Redo (last 6h)',
       TO_CHAR(ROUND(NVL(SUM(blocks*block_size),0)/1073741824,2),'990.00') ||
       ' GB  in ' || COUNT(*) || ' logs'
FROM   v$archived_log
WHERE  completion_time >= SYSDATE - 6/24
  AND  standby_dest    = 'NO';

-- =====================================================================
-- SECTION B: LAUNCH MASTER CLEANUP JOB
-- =====================================================================
PROMPT
PROMPT ============================================================
PROMPT  [B] LAUNCHING P1RDS_MASTER_CLEANUP
PROMPT      Master job will detect already-SUCCEEDED sub-jobs and
PROMPT      skip them automatically. Only pending jobs will start.
PROMPT ============================================================
PROMPT

EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_MASTER_CLEANUP', use_current_session => FALSE);

PROMPT
PROMPT  >> Job launched. Verifying it is running...
PROMPT

-- Brief pause to let the job register (scheduler latency)
EXEC DBMS_SESSION.SLEEP(3);

-- Confirm running
COLUMN job_name   FORMAT A28  HEADING 'Job'
COLUMN elapsed    FORMAT A16  HEADING 'Elapsed'
COLUMN cpu_used   FORMAT A16  HEADING 'CPU Used'

SELECT job_name,
       SUBSTR(TO_CHAR(elapsed_time),2,12) AS elapsed,
       SUBSTR(TO_CHAR(cpu_used),2,12)     AS cpu_used
FROM   dba_scheduler_running_jobs
WHERE  job_name LIKE 'P1RDS%'
ORDER BY job_name;

PROMPT
PROMPT  (No rows above = master job launched sub-jobs and exited coordinator;
PROMPT   sub-jobs will appear shortly in dba_scheduler_running_jobs)
PROMPT

-- =====================================================================
-- SECTION C: WHAT TO DO NEXT
-- =====================================================================
PROMPT ============================================================
PROMPT  [C] NEXT STEPS DURING THE WINDOW
PROMPT ============================================================
PROMPT
PROMPT  Monitor progress (run in a separate session, repeat anytime):
PROMPT    @p1rds_monitor.sql
PROMPT
PROMPT  Emergency stop (if needed before &CUTOFF_HOUR:00 CDT auto-stop):
PROMPT    EXEC DBMS_SCHEDULER.STOP_JOB('P1RDS_MASTER_CLEANUP', force => FALSE);
PROMPT
PROMPT  After the window ends, run the post-window report:
PROMPT    @p1rds_post_window2_report.sql
PROMPT
PROMPT  Log file for this run:
PROMPT    &spool_file
PROMPT ============================================================
PROMPT

SPOOL OFF
