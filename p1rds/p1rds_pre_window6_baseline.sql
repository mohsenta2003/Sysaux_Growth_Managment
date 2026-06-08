-- =====================================================================
-- P1RDS SYSAUX Cleanup -- Pre-Window 2 Baseline Report
-- Run as SYSDBA before starting the Window 2 job
-- Usage:  @p1rds_pre_window2_baseline.sql
-- Output: /home/oracle/mohsen/v1.0/p1rds_pre_w2_baseline_<timestamp>.log
-- =====================================================================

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
SELECT '/home/oracle/mohsen/v1.0/p1rds_pre_w2_baseline_'
       || TO_CHAR(SYSDATE,'YYYYMMDD_HH24MI') || '.log' AS spool_file
FROM DUAL;

SPOOL &spool_file

PROMPT
PROMPT ============================================================
PROMPT  P1RDS PRE-WINDOW 2 BASELINE  --  Run BEFORE starting job
PROMPT ============================================================

-- =====================================================================
-- [1] SPM Full Report  (SMB space, baselines, disabled/not-accepted)
-- =====================================================================
EXEC sysaux_spm_admin_pkg.report_all(p_detail_level => 'SUMMARY');

-- =====================================================================
-- [2] Sub-job scheduler status  (which jobs are SUCCEEDED vs pending)
-- =====================================================================
PROMPT
PROMPT ============================================================
PROMPT  [2] SCHEDULER JOB STATUS (P1RDS sub-jobs)
PROMPT ============================================================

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

-- =====================================================================
-- [3] Storage health snapshot
-- =====================================================================
PROMPT
PROMPT ============================================================
PROMPT  [3] STORAGE HEALTH
PROMPT ============================================================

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
-- [4] PRE-RUN SUMMARY  (from SYSAUX_SPM_REPORT_LOG)
-- =====================================================================
PROMPT
PROMPT ============================================================
PROMPT  [4] PRE-RUN SUMMARY  (from SYSAUX_SPM_REPORT_LOG)
PROMPT ============================================================

-- 4a: Current SYSAUX occupant sizes (live — no log table needed)
PROMPT
PROMPT --- 4a. Current SYSAUX Occupant Sizes ---

COLUMN occupant  FORMAT A35          HEADING 'Occupant'
COLUMN occ_gb    FORMAT 990.0000     HEADING 'Space (GB)'

SELECT occupant_name                                AS occupant,
       ROUND(space_usage_kbytes/1024/1024, 4)       AS occ_gb
FROM   v$sysaux_occupants
WHERE  space_usage_kbytes > 0
ORDER BY space_usage_kbytes DESC
FETCH FIRST 10 ROWS ONLY;

-- 4b: Last 5 report_all snapshots from log (trend of baseline counts / SMB size)
PROMPT
PROMPT --- 4b. Historical report_all Snapshots (last 5 entries) ---

COLUMN snap_time   FORMAT A16          HEADING 'Time'
COLUMN total_bl    FORMAT 999,999,999  HEADING 'Total Baselines'
COLUMN smb_gb      FORMAT 990.0000     HEADING 'SMB (GB)'
COLUMN disabled_bl FORMAT 999,999,999  HEADING 'Disabled'
COLUMN awr_snaps   FORMAT 999,999      HEADING 'AWR Snaps'

SELECT TO_CHAR(report_date,'MM/DD HH24:MI')     AS snap_time,
       baselines_before                           AS total_bl,
       ROUND(space_before_mb/1024, 4)            AS smb_gb,
       possible_drop_count                        AS disabled_bl,
       awr_obj_count                              AS awr_snaps
FROM   sysaux_spm_report_log
WHERE  report_type = 'REPORT'
ORDER BY report_id DESC
FETCH FIRST 5 ROWS ONLY;

-- 4c: All bulk cleanup windows run to date (cumulative progress)
PROMPT
PROMPT --- 4c. All Bulk Cleanup Windows To Date ---

COLUMN bulk_target   FORMAT A20          HEADING 'Target'
COLUMN started       FORMAT A14          HEADING 'Started'
COLUMN bulk_status   FORMAT A10          HEADING 'Status'
COLUMN plans_dropped FORMAT 999,999,999  HEADING 'Dropped'
COLUMN remaining_cnt FORMAT 999,999,999  HEADING 'Remaining'
COLUMN elapsed_hours FORMAT 990.00       HEADING 'Hrs'
COLUMN stop_reason   FORMAT A20          HEADING 'Stop Reason'

SELECT bulk_target,
       TO_CHAR(report_date,'MM/DD HH24:MI')  AS started,
       bulk_status,
       plans_dropped,
       remaining_cnt,
       elapsed_hours,
       stop_reason
FROM   sysaux_spm_report_log
WHERE  report_type = 'BULK_CLEANUP'
  AND  parent_id   IS NULL
ORDER BY report_id;

-- 4d: Cumulative totals across all windows
PROMPT
PROMPT --- 4d. Cumulative Project Totals (all windows to date) ---

COLUMN metric FORMAT A45  HEADING 'Metric'
COLUMN value  FORMAT A30  HEADING 'Value'

SELECT 'Total windows run'                       AS metric,
       TO_CHAR(COUNT(DISTINCT TRUNC(report_date))) AS value
FROM   sysaux_spm_report_log
WHERE  report_type = 'BULK_CLEANUP'
  AND  parent_id   IS NULL
UNION ALL
SELECT 'Total sub-jobs run',
       TO_CHAR(COUNT(*))
FROM   sysaux_spm_report_log
WHERE  report_type = 'BULK_CLEANUP'
  AND  parent_id   IS NULL
UNION ALL
SELECT 'Total plans dropped (all windows)',
       TO_CHAR(SUM(plans_dropped),'999,999,999')
FROM   sysaux_spm_report_log
WHERE  report_type = 'BULK_CLEANUP'
  AND  parent_id   IS NULL
UNION ALL
SELECT 'Sub-jobs fully completed',
       TO_CHAR(COUNT(CASE WHEN bulk_status = 'COMPLETED' THEN 1 END))
FROM   sysaux_spm_report_log
WHERE  report_type = 'BULK_CLEANUP'
  AND  parent_id   IS NULL
UNION ALL
SELECT 'Sub-jobs pending (not yet COMPLETED)',
       TO_CHAR(COUNT(CASE WHEN NVL(bulk_status,'?') != 'COMPLETED' THEN 1 END))
FROM   sysaux_spm_report_log
WHERE  report_type = 'BULK_CLEANUP'
  AND  parent_id   IS NULL;

PROMPT
PROMPT ============================================================
PROMPT  Baseline complete. Spool file saved to: &spool_file
PROMPT  Start Window 2 when ready:
PROMPT  EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_MASTER_CLEANUP', use_current_session => FALSE);
PROMPT ============================================================
PROMPT

SPOOL OFF
