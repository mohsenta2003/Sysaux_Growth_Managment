-- =====================================================================
-- P1RDS SYSAUX Cleanup -- Post-Window 2 Report
-- Run as SYSDBA AFTER the Window 2 job completes / stops
-- Usage:  @p1rds_post_window2_report.sql
-- Output: /home/oracle/mohsen/v1.0/p1rds_post_w2_report_<timestamp>.log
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
SELECT '/home/oracle/mohsen/v1.0/p1rds_post_w2_report_'
       || TO_CHAR(SYSDATE,'YYYYMMDD_HH24MI') || '.log' AS spool_file
FROM DUAL;

SPOOL &spool_file

PROMPT
PROMPT ============================================================
PROMPT  P1RDS POST-WINDOW 2 REPORT  --  Run AFTER job completes
PROMPT ============================================================

-- =====================================================================
-- [1] SPM Full Report  (current state after cleanup)
-- =====================================================================
EXEC sysaux_spm_admin_pkg.report_all(p_detail_level => 'SUMMARY');

-- =====================================================================
-- [2] Window 2 cleanup result (latest bulk cleanup run)
-- =====================================================================
PROMPT
PROMPT ============================================================
PROMPT  [2] WINDOW 2 CLEANUP RESULT  (latest run summary)
PROMPT ============================================================

COLUMN started       FORMAT A14    HEADING 'Started'
COLUMN bulk_status   FORMAT A10    HEADING 'Status'
COLUMN candidates    FORMAT 999,999,999  HEADING 'Candidates'
COLUMN plans_dropped FORMAT 999,999,999  HEADING 'Dropped'
COLUMN remaining_cnt FORMAT 999,999,999  HEADING 'Remaining'
COLUMN pct_done      FORMAT 990.0        HEADING '% Done'
COLUMN elapsed_hours FORMAT 990.00       HEADING 'Hrs'
COLUMN plans_per_hr  FORMAT 999,999,999  HEADING 'Plans/Hr'
COLUMN est_hrs_left  FORMAT 990.0        HEADING 'Est Hrs Left'
COLUMN stop_reason   FORMAT A20          HEADING 'Stop Reason'

SELECT TO_CHAR(report_date,'MM/DD HH24:MI')                              AS started,
       bulk_status,
       baselines_before                                                    AS candidates,
       plans_dropped,
       remaining_cnt,
       ROUND(plans_dropped/NULLIF(baselines_before,0)*100,1)              AS pct_done,
       elapsed_hours,
       ROUND(plans_dropped/NULLIF(elapsed_hours,0))                       AS plans_per_hr,
       ROUND(remaining_cnt/NULLIF(plans_dropped/NULLIF(elapsed_hours,0),0),1) AS est_hrs_left,
       stop_reason
FROM   sysaux_spm_report_log
WHERE  report_type = 'BULK_CLEANUP'
  AND  parent_id   IS NULL
ORDER BY report_id DESC
FETCH FIRST 3 ROWS ONLY;

-- =====================================================================
-- [3] Final scheduler job status (all P1RDS sub-jobs)
-- =====================================================================
PROMPT
PROMPT ============================================================
PROMPT  [3] SCHEDULER JOB STATUS  (final state)
PROMPT ============================================================

COLUMN job_name  FORMAT A28   HEADING 'Job'
COLUMN state     FORMAT A12   HEADING 'State'
COLUMN last_run  FORMAT A16   HEADING 'Last Run'
COLUMN duration  FORMAT A14   HEADING 'Duration'
COLUMN last_stat FORMAT A10   HEADING 'Last Status'

SELECT j.job_name,
       j.state,
       TO_CHAR(d.actual_start_date, 'MM/DD HH24:MI')  AS last_run,
       SUBSTR(TO_CHAR(d.run_duration),2,12)             AS duration,
       d.status                                          AS last_stat
FROM   dba_scheduler_jobs j
LEFT JOIN (
       SELECT job_name, actual_start_date, run_duration, status,
              ROW_NUMBER() OVER (PARTITION BY job_name ORDER BY actual_start_date DESC) AS rn
       FROM   dba_scheduler_job_run_details
       WHERE  job_name LIKE 'P1RDS%'
) d ON d.job_name = j.job_name AND d.rn = 1
WHERE  j.job_name LIKE 'P1RDS%'
ORDER BY j.job_name;

-- =====================================================================
-- [4] Storage health snapshot (post-window)
-- =====================================================================
PROMPT
PROMPT ============================================================
PROMPT  [4] STORAGE HEALTH  (post-window)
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
SELECT 'Archive Redo (this window)',
       TO_CHAR(ROUND(NVL(SUM(blocks*block_size),0)/1073741824,2),'990.00') ||
       ' GB  in ' || COUNT(*) || ' logs'
FROM   v$archived_log
WHERE  completion_time >= SYSDATE - 8/24
  AND  standby_dest    = 'NO';

-- =====================================================================
-- [5] WINDOW ACTION SUMMARY  (from log table — what actually happened)
-- =====================================================================
PROMPT
PROMPT ============================================================
PROMPT  [5] WINDOW ACTION SUMMARY  (from SYSAUX_SPM_REPORT_LOG)
PROMPT ============================================================

-- 5a: Before vs After comparison (two most recent REPORT entries)
PROMPT
PROMPT --- 5a. Before / After Comparison (last two report_all snapshots) ---

COLUMN snapshot    FORMAT A20          HEADING 'Snapshot'
COLUMN snap_time   FORMAT A16          HEADING 'Time'
COLUMN total_bl    FORMAT 999,999,999  HEADING 'Total Baselines'
COLUMN smb_gb      FORMAT 990.0000     HEADING 'SMB (GB)'
COLUMN disabled_bl FORMAT 999,999,999  HEADING 'Disabled'
COLUMN awr_snaps   FORMAT 999,999      HEADING 'AWR Snaps'

SELECT CASE ROW_NUMBER() OVER (ORDER BY report_id DESC)
         WHEN 1 THEN 'AFTER  (current)'
         ELSE        'BEFORE (pre-run)'
       END                                          AS snapshot,
       TO_CHAR(report_date,'MM/DD HH24:MI')          AS snap_time,
       baselines_before                               AS total_bl,
       ROUND(space_before_mb/1024, 4)                AS smb_gb,
       possible_drop_count                            AS disabled_bl,
       awr_obj_count                                  AS awr_snaps
FROM   sysaux_spm_report_log
WHERE  report_type = 'REPORT'
ORDER BY report_id DESC
FETCH FIRST 2 ROWS ONLY;

-- 5b: Delta summary (baselines dropped and space reclaimed this window)
PROMPT
PROMPT --- 5b. Window 2 Delta (baselines dropped / space freed) ---

COLUMN metric  FORMAT A45  HEADING 'Metric'
COLUMN value   FORMAT A30  HEADING 'Value'

SELECT metric, value FROM (
  WITH snapshots AS (
    SELECT baselines_before,
           ROUND(space_before_mb/1024, 2)  AS smb_gb,
           ROW_NUMBER() OVER (ORDER BY report_id DESC) AS rn
    FROM   sysaux_spm_report_log
    WHERE  report_type = 'REPORT'
    FETCH FIRST 2 ROWS ONLY
  ),
  after_  AS (SELECT baselines_before AS bl_after,  smb_gb AS gb_after  FROM snapshots WHERE rn = 1),
  before_ AS (SELECT baselines_before AS bl_before, smb_gb AS gb_before FROM snapshots WHERE rn = 2)
  SELECT 'Baselines at start of window'         AS metric,
         TO_CHAR(bl_before,'999,999,999')        AS value
  FROM   before_
  UNION ALL
  SELECT 'Baselines at end of window',
         TO_CHAR(bl_after,'999,999,999')
  FROM   after_
  UNION ALL
  SELECT 'Baselines dropped this window',
         TO_CHAR(bl_before - bl_after,'999,999,999')
  FROM   before_, after_
  UNION ALL
  SELECT 'SMB space at start (GB)',
         TO_CHAR(gb_before,'990.00')
  FROM   before_
  UNION ALL
  SELECT 'SMB space at end (GB)',
         TO_CHAR(gb_after,'990.00')
  FROM   after_
  UNION ALL
  SELECT 'Space freed this window (GB)',
         TO_CHAR(gb_before - gb_after,'990.00')
  FROM   before_, after_
);

-- 5c: All bulk cleanup sub-job runs logged this window (last 8 hours)
PROMPT
PROMPT --- 5c. Bulk Cleanup Sub-Job Runs This Window (last 8h from log) ---

COLUMN bulk_target   FORMAT A20          HEADING 'Target'
COLUMN started       FORMAT A14          HEADING 'Started'
COLUMN bulk_status   FORMAT A10          HEADING 'Status'
COLUMN plans_dropped FORMAT 999,999,999  HEADING 'Dropped'
COLUMN remaining_cnt FORMAT 999,999,999  HEADING 'Remaining'
COLUMN elapsed_hours FORMAT 990.00       HEADING 'Hrs'
COLUMN fra_pct_max   FORMAT 990.0        HEADING 'Peak FRA%'
COLUMN stop_reason   FORMAT A20          HEADING 'Stop Reason'

SELECT bulk_target,
       TO_CHAR(report_date,'MM/DD HH24:MI')   AS started,
       bulk_status,
       plans_dropped,
       remaining_cnt,
       elapsed_hours,
       (SELECT MAX(l2.fra_pct)
        FROM   sysaux_spm_report_log l2
        WHERE  l2.parent_id = l.report_id
          AND  l2.report_type = 'BULK_PROGRESS') AS fra_pct_max,
       stop_reason
FROM   sysaux_spm_report_log l
WHERE  report_type = 'BULK_CLEANUP'
  AND  parent_id   IS NULL
  AND  report_date >= SYSDATE - 8/24
ORDER BY report_id;

-- 5d: Total across all bulk cleanup runs this window + cumulative all-time
PROMPT
PROMPT --- 5d. Window 2 Totals (all sub-jobs combined) ---

COLUMN metric FORMAT A45  HEADING 'Metric'
COLUMN value  FORMAT A30  HEADING 'Value'

SELECT 'Sub-jobs run this window'               AS metric,
       TO_CHAR(COUNT(*))                         AS value
FROM   sysaux_spm_report_log
WHERE  report_type = 'BULK_CLEANUP'
  AND  parent_id   IS NULL
  AND  report_date >= SYSDATE - 8/24
UNION ALL
SELECT 'Total plans dropped (this window)',
       TO_CHAR(SUM(plans_dropped),'999,999,999')
FROM   sysaux_spm_report_log
WHERE  report_type = 'BULK_CLEANUP'
  AND  parent_id   IS NULL
  AND  report_date >= SYSDATE - 8/24
UNION ALL
SELECT 'Sub-jobs completed fully (SUCCEEDED)',
       TO_CHAR(COUNT(CASE WHEN bulk_status = 'COMPLETED' THEN 1 END))
FROM   sysaux_spm_report_log
WHERE  report_type = 'BULK_CLEANUP'
  AND  parent_id   IS NULL
  AND  report_date >= SYSDATE - 8/24
UNION ALL
SELECT 'Sub-jobs stopped — time limit (MAX_HOURS)',
       TO_CHAR(COUNT(CASE WHEN stop_reason LIKE '%MAX_HOURS%' THEN 1 END))
FROM   sysaux_spm_report_log
WHERE  report_type = 'BULK_CLEANUP'
  AND  parent_id   IS NULL
  AND  report_date >= SYSDATE - 8/24
UNION ALL
SELECT 'Sub-jobs stopped — FRA limit',
       TO_CHAR(COUNT(CASE WHEN stop_reason LIKE '%FRA%' THEN 1 END))
FROM   sysaux_spm_report_log
WHERE  report_type = 'BULK_CLEANUP'
  AND  parent_id   IS NULL
  AND  report_date >= SYSDATE - 8/24
UNION ALL
SELECT '--- Cumulative (all windows to date) ---',
       '---'
FROM   DUAL
UNION ALL
SELECT 'Total plans dropped (all windows)',
       TO_CHAR(SUM(plans_dropped),'999,999,999')
FROM   sysaux_spm_report_log
WHERE  report_type = 'BULK_CLEANUP'
  AND  parent_id   IS NULL
UNION ALL
SELECT 'Total sub-jobs completed (all windows)',
       TO_CHAR(COUNT(CASE WHEN bulk_status = 'COMPLETED' THEN 1 END))
FROM   sysaux_spm_report_log
WHERE  report_type = 'BULK_CLEANUP'
  AND  parent_id   IS NULL;

PROMPT
PROMPT ============================================================
PROMPT  Post-window report complete. Spool file saved to: &spool_file
PROMPT ============================================================
PROMPT

SPOOL OFF
