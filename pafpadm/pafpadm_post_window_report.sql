-- =====================================================================
-- PAFPADM SYSAUX Cleanup — Post-Window Report
-- =====================================================================
-- Run this AFTER cleanup completes to verify results
-- Compare with pre-window baseline to calculate space reclaimed
--
-- Usage:
--   sqlplus / as sysdba
--   @pafpadm_post_window_report.sql
-- =====================================================================

SET ECHO OFF
SET FEEDBACK OFF
SET VERIFY OFF
SET HEADING ON
SET LINESIZE 200
SET PAGESIZE 100
SET TRIMOUT ON
SET TRIMSPOOL ON

-- Generate timestamped output file
COLUMN spool_file NEW_VALUE spool_file_name NOPRINT
SELECT '/tmp/pafpadm_post_report_' || TO_CHAR(SYSDATE, 'YYYYMMDD_HH24MISS') || '.log' AS spool_file
FROM dual;

SPOOL &spool_file_name

PROMPT =====================================================================
PROMPT PAFPADM SYSAUX Cleanup - Post-Window Report
PROMPT =====================================================================
PROMPT

SELECT 'Report Time: ' || TO_CHAR(SYSDATE, 'YYYY-MM-DD HH24:MI:SS') AS info FROM dual;
SELECT 'Database: ' || name AS info FROM v$database;
SELECT 'Host: ' || host_name AS info FROM v$instance;

PROMPT
PROMPT =====================================================================
PROMPT [1] FINAL BASELINE COUNT
PROMPT =====================================================================

COLUMN total_baselines FORMAT 999,999,999 HEADING 'Remaining Baselines'
SELECT COUNT(*) AS total_baselines
FROM SYS.SQLOBJ$
WHERE obj_type = 2;

PROMPT
PROMPT =====================================================================
PROMPT [2] SYSAUX TABLESPACE USAGE (AFTER CLEANUP)
PROMPT =====================================================================

COLUMN tablespace_name FORMAT A15 HEADING 'Tablespace'
COLUMN size_gb FORMAT 999,990.00 HEADING 'Size (GB)'
COLUMN used_gb FORMAT 999,990.00 HEADING 'Used (GB)'
COLUMN free_gb FORMAT 999,990.00 HEADING 'Free (GB)'
COLUMN pct_used FORMAT 990.0 HEADING 'Used %'

SELECT
    tablespace_name,
    ROUND(SUM(bytes)/1024/1024/1024, 2) AS size_gb,
    ROUND(SUM(bytes - NVL(free_bytes,0))/1024/1024/1024, 2) AS used_gb,
    ROUND(SUM(NVL(free_bytes,0))/1024/1024/1024, 2) AS free_gb,
    ROUND((SUM(bytes - NVL(free_bytes,0))/SUM(bytes)) * 100, 1) AS pct_used
FROM (
    SELECT
        tablespace_name,
        bytes,
        0 AS free_bytes
    FROM dba_data_files
    WHERE tablespace_name = 'SYSAUX'
    UNION ALL
    SELECT
        tablespace_name,
        0 AS bytes,
        bytes AS free_bytes
    FROM dba_free_space
    WHERE tablespace_name = 'SYSAUX'
)
GROUP BY tablespace_name;

PROMPT
PROMPT =====================================================================
PROMPT [3] SMB SEGMENT SIZES (AFTER CLEANUP)
PROMPT =====================================================================

COLUMN segment_name FORMAT A25 HEADING 'Segment'
COLUMN gb FORMAT 999,990.00 HEADING 'Size (GB)'

SELECT
    segment_name,
    ROUND(SUM(bytes)/1024/1024/1024, 2) AS gb
FROM dba_segments
WHERE tablespace_name = 'SYSAUX'
  AND segment_name IN ('SQLOBJ$PLAN','SQLOBJ$AUXDATA','SQL$TEXT','SQLOBJ$DATA','SQLOBJ$','SQL$')
GROUP BY segment_name
ORDER BY gb DESC;

PROMPT
PROMPT =====================================================================
PROMPT [4] CLEANUP JOB HISTORY
PROMPT =====================================================================

COLUMN job_name FORMAT A32 HEADING 'Job Name'
COLUMN log_date FORMAT A20 HEADING 'Completion Time'
COLUMN status FORMAT A12 HEADING 'Status'
COLUMN run_duration FORMAT A15 HEADING 'Duration'

SELECT
    job_name,
    TO_CHAR(log_date, 'YYYY-MM-DD HH24:MI:SS') AS log_date,
    status,
    SUBSTR(TO_CHAR(run_duration), 2, 12) AS run_duration
FROM dba_scheduler_job_run_details
WHERE job_name LIKE 'PAFPADM%'
  AND log_date >= TRUNC(SYSDATE) - 2
ORDER BY log_date DESC;

PROMPT
PROMPT =====================================================================
PROMPT [5] CLEANUP PROGRESS LOG (Last 15 entries)
PROMPT =====================================================================

COLUMN report_date FORMAT A20 HEADING 'Date/Time'
COLUMN bulk_target FORMAT A15 HEADING 'Target'
COLUMN plans_dropped FORMAT 999,999,999 HEADING 'Dropped'
COLUMN remaining_cnt FORMAT 999,999,999 HEADING 'Remaining'
COLUMN pct_done FORMAT 990.0 HEADING '% Done'
COLUMN elapsed_hrs FORMAT 990.00 HEADING 'Hrs'
COLUMN plans_per_hr FORMAT 999,999,999 HEADING 'Rate/Hr'
COLUMN stop_reason FORMAT A25 HEADING 'Stop Reason'

SELECT
    TO_CHAR(report_date, 'MM/DD HH24:MI') AS report_date,
    bulk_target,
    plans_dropped,
    remaining_cnt,
    ROUND(plans_dropped / NULLIF(baselines_before, 0) * 100, 1) AS pct_done,
    elapsed_hours AS elapsed_hrs,
    ROUND(plans_dropped / NULLIF(elapsed_hours, 0)) AS plans_per_hr,
    stop_reason
FROM sysaux_spm_report_log
WHERE report_type = 'BULK_CLEANUP'
  AND parent_id IS NULL
ORDER BY report_id DESC
FETCH FIRST 15 ROWS ONLY;

PROMPT
PROMPT =====================================================================
PROMPT [6] SUMMARY STATISTICS
PROMPT =====================================================================

COLUMN metric FORMAT A30 HEADING 'Metric'
COLUMN value FORMAT A50 HEADING 'Value'

SELECT
    'Total Cleanup Jobs' AS metric,
    TO_CHAR(COUNT(*)) AS value
FROM dba_scheduler_jobs
WHERE job_name LIKE 'PAFPADM_CLN_%'
UNION ALL
SELECT
    'Successful Jobs' AS metric,
    TO_CHAR(COUNT(DISTINCT job_name)) AS value
FROM dba_scheduler_job_run_details
WHERE job_name LIKE 'PAFPADM_CLN_%'
  AND status = 'SUCCEEDED'
  AND log_date >= TRUNC(SYSDATE) - 2
UNION ALL
SELECT
    'Failed Jobs' AS metric,
    TO_CHAR(COUNT(DISTINCT job_name)) AS value
FROM dba_scheduler_job_run_details
WHERE job_name LIKE 'PAFPADM_CLN_%'
  AND status = 'FAILED'
  AND log_date >= TRUNC(SYSDATE) - 2
UNION ALL
SELECT
    'Total Baselines Dropped' AS metric,
    TO_CHAR(SUM(plans_dropped), '999,999,999') AS value
FROM sysaux_spm_report_log
WHERE report_type = 'BULK_CLEANUP'
  AND parent_id IS NULL
  AND report_date >= TRUNC(SYSDATE) - 2
UNION ALL
SELECT
    'Total Hours Elapsed' AS metric,
    TO_CHAR(ROUND(SUM(elapsed_hours), 2), '999,990.00') AS value
FROM sysaux_spm_report_log
WHERE report_type = 'BULK_CLEANUP'
  AND parent_id IS NULL
  AND report_date >= TRUNC(SYSDATE) - 2;

PROMPT
PROMPT =====================================================================
PROMPT Post-window report saved to: &spool_file_name
PROMPT =====================================================================
PROMPT
PROMPT COMPARE WITH PRE-WINDOW BASELINE TO CALCULATE:
PROMPT   - Baselines dropped = Before - After
PROMPT   - Space reclaimed = Before GB - After GB
PROMPT =====================================================================

SPOOL OFF

SET FEEDBACK ON
SET VERIFY ON
