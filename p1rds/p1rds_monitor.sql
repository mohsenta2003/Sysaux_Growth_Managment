-- =====================================================================
-- P1RDS SYSAUX Cleanup Monitor
-- Works in: SQL*Plus, Toad, SQLcl, SQL Developer
-- Run:  @p1rds_monitor.sql   (SQL*Plus/SQLcl)
--       Or execute as script in Toad
-- =====================================================================

SET LINESIZE 220
SET PAGESIZE 60
SET FEEDBACK OFF
SET VERIFY OFF
SET ECHO OFF
SET TRIMOUT ON
SET TRIMSPOOL ON
SET HEADING ON

-- =====================================================================
-- Section 1: Running Scheduler Jobs
-- =====================================================================

PROMPT
PROMPT ============================================================
PROMPT  [1] RUNNING JOBS
PROMPT ============================================================

COLUMN job_name     FORMAT A28              HEADING 'Job Name'
COLUMN elapsed      FORMAT A16              HEADING 'Elapsed'
COLUMN cpu_used     FORMAT A16              HEADING 'CPU Used'

SELECT job_name, SUBSTR(TO_CHAR (elapsed_time), 2, 12) AS elapsed, SUBSTR(TO_CHAR (cpu_used), 2, 12) AS cpu_used
FROM dba_scheduler_running_jobs
WHERE
    job_name LIKE 'P1RDS%'
ORDER BY job_name;

-- =====================================================================
-- Section 2: Current Job Summary (latest run)
-- =====================================================================

PROMPT
PROMPT ============================================================
PROMPT  [2] CURRENT JOB RUN (latest)
PROMPT ============================================================

COLUMN started       FORMAT A14    HEADING 'Started'
COLUMN bulk_status   FORMAT A10    HEADING 'Status'
COLUMN candidates    FORMAT 999,999,999  HEADING 'Candidates'
COLUMN plans_dropped FORMAT 999,999,999  HEADING 'Dropped'
COLUMN remaining_cnt FORMAT 999,999,999  HEADING 'Remaining'
COLUMN pct_done      FORMAT 990.0        HEADING '% Done'
COLUMN elapsed_hours FORMAT 990.00        HEADING 'Hrs'
COLUMN plans_per_hr  FORMAT 999,999,999  HEADING 'Plans/Hr'
COLUMN stop_reason   FORMAT A40          HEADING 'Stop Reason'

SELECT
    TO_CHAR (report_date, 'MM/DD HH24:MI') AS started,
    bulk_status,
    baselines_before AS candidates,
    plans_dropped,
    remaining_cnt,
    ROUND(
        plans_dropped / NULLIF(baselines_before, 0) * 100,
        1
    ) AS pct_done,
    elapsed_hours,
    ROUND(
        plans_dropped / NULLIF(elapsed_hours, 0)
    ) AS plans_per_hr,
    ROUND(
        remaining_cnt / NULLIF(
            plans_dropped / NULLIF(elapsed_hours, 0),
            0
        ),
        1
    ) AS est_hrs_left,
    stop_reason
FROM sysaux_spm_report_log
WHERE
    report_type = 'BULK_CLEANUP'
    AND parent_id IS NULL
ORDER BY report_id DESC FETCH FIRST 1 ROW ONLY;

-- =====================================================================
-- Section 3: Batch Progress (latest 5 batches)
-- =====================================================================

PROMPT
PROMPT ============================================================
PROMPT  [3] BATCH PROGRESS  (latest 5 batches)
PROMPT ============================================================

COLUMN batch_seq     FORMAT 9999    HEADING 'Seq'
COLUMN batch_time    FORMAT A14     HEADING 'Time'
COLUMN plans_dropped FORMAT 999,999,999 HEADING 'Cumul Dropped'
COLUMN batch_dropped FORMAT 999,999,999 HEADING 'This Batch'
COLUMN remaining_cnt FORMAT 999,999,999 HEADING 'Remaining'
COLUMN elapsed_hours FORMAT 990.000   HEADING 'Hrs'
COLUMN plans_per_hr  FORMAT 999,999,999 HEADING 'Plans/Hr'
COLUMN fra_pct       FORMAT 990.0   HEADING 'FRA%'

SELECT
    batch_seq,
    TO_CHAR (last_update, 'HH24:MI:SS') AS batch_time,
    plans_dropped,
    batch_dropped,
    remaining_cnt,
    elapsed_hours,
    ROUND(
        plans_dropped / NULLIF(elapsed_hours, 0)
    ) AS plans_per_hr,
    ROUND(
        remaining_cnt / NULLIF(
            plans_dropped / NULLIF(elapsed_hours, 0),
            0
        ),
        1
    ) AS est_hrs_left,
    fra_pct
FROM sysaux_spm_report_log
WHERE
    report_type = 'BULK_PROGRESS'
ORDER BY
    report_id DESC,
    batch_seq DESC FETCH FIRST 5 ROWS ONLY;

-- =====================================================================
-- Section 4: Live Sessions (V$SESSION)
-- =====================================================================

PROMPT
PROMPT ============================================================
PROMPT  [4] LIVE SESSIONS
PROMPT ============================================================

COLUMN sid          FORMAT 99999   HEADING 'SID'
COLUMN module       FORMAT A30     HEADING 'Module'
COLUMN action       FORMAT A35     HEADING 'Action'
COLUMN secs         FORMAT 99999   HEADING 'Secs'

SELECT
    sid,
    module,
    action,
    last_call_et AS secs
FROM v$session
WHERE
    module LIKE 'P1RDS%'
    OR module LIKE 'SYSAUX%'
ORDER BY module, sid;

-- =====================================================================
-- Section 5: Storage Health
-- =====================================================================

PROMPT
PROMPT ============================================================
PROMPT  [5] STORAGE HEALTH
PROMPT ============================================================

COLUMN metric  FORMAT A35  HEADING 'Metric'
COLUMN value   FORMAT A50  HEADING 'Value'

SELECT 'FRA Usage' AS metric, ROUND(
        space_used * 100 / NULLIF(space_limit, 0), 1
    ) || '%' || '  (' || ROUND(space_used / 1073741824, 1) || ' / ' || ROUND(space_limit / 1073741824, 0) || ' GB)' AS value
FROM v$recovery_file_dest
UNION ALL
SELECT
    'Archive Dest1 Status',
    status || CASE
        WHEN error IS NOT NULL THEN '  Error: ' || error
        ELSE '  [OK]'
    END
FROM v$archive_dest
WHERE
    dest_id = 1
UNION ALL
SELECT 'SMB Space (SYSAUX)', TO_CHAR (
        ROUND(
            space_usage_kbytes / 1024 / 1024, 2
        ), '990.00'
    ) || ' GB'
FROM v$sysaux_occupants
WHERE
    occupant_name = 'SQL_MANAGEMENT_BASE'
UNION ALL
SELECT 'Archive Redo (last 6h)', TO_CHAR (
        ROUND(
            NVL (SUM(blocks * block_size), 0) / 1073741824, 2
        ), '990.00'
    ) || ' GB  in ' || COUNT(*) || ' logs'
FROM v$archived_log
WHERE
    completion_time >= SYSDATE - 6 / 24
    AND standby_dest = 'NO';

-- =====================================================================
-- Section 6: PGA Memory Health
-- =====================================================================

PROMPT
PROMPT ============================================================
PROMPT  [6] PGA MEMORY HEALTH
PROMPT ============================================================

COLUMN pga_metric FORMAT A35 HEADING 'Metric'
COLUMN pga_gb     FORMAT 999.99 HEADING 'VALUE_GB'
COLUMN pga_pct    FORMAT 999.9 HEADING 'PCT_OF_LIMIT'

SELECT
    'PGA Aggregate Limit (Hard Crash)' AS pga_metric,
    TO_NUMBER (value) / 1024 / 1024 / 1024 AS pga_gb,
    NULL AS pga_pct
FROM v$parameter
WHERE
    name = 'pga_aggregate_limit'
UNION ALL
SELECT 'Current PGA Allocated', value / 1024 / 1024 / 1024, ROUND(
        (
            value / NULLIF(
                (
                    SELECT TO_NUMBER (value)
                    FROM v$parameter
                    WHERE
                        name = 'pga_aggregate_limit'
                ), 0
            )
        ) * 100, 1
    )
FROM v$pgastat
WHERE
    name = 'total PGA allocated'
UNION ALL
SELECT 'Maximum PGA Ever Allocated', value / 1024 / 1024 / 1024, ROUND(
        (
            value / NULLIF(
                (
                    SELECT TO_NUMBER (value)
                    FROM v$parameter
                    WHERE
                        name = 'pga_aggregate_limit'
                ), 0
            )
        ) * 100, 1
    )
FROM v$pgastat
WHERE
    name = 'maximum PGA allocated';

-- =====================================================================
-- Section 7: Baseline Count  *** SLOW — full scan on 106M rows ***
-- =====================================================================

PROMPT
PROMPT ============================================================
PROMPT  [7] TOTAL BASELINES  (slow query -- ~30-60 sec)
PROMPT ============================================================

COLUMN total_baselines FORMAT 999,999,999 HEADING 'Total Baselines'

SELECT COUNT(*) AS total_baselines
FROM SYS.SQLOBJ$
WHERE
    obj_type = 2;

-- =====================================================================
-- Section 8: Scheduler History
-- =====================================================================

PROMPT
PROMPT ============================================================
PROMPT  [8] SCHEDULER HISTORY  (last 10 runs)
PROMPT ============================================================

COLUMN job_name    FORMAT A28   HEADING 'Job'
COLUMN started     FORMAT A14   HEADING 'Started'
COLUMN duration    FORMAT A16   HEADING 'Duration'
COLUMN status      FORMAT A10   HEADING 'Status'
COLUMN error_info  FORMAT A50   HEADING 'Error / Info'

SELECT
    job_name,
    TO_CHAR (
        actual_start_date,
        'MM/DD HH24:MI'
    ) AS started,
    SUBSTR(TO_CHAR (run_duration), 2, 12) AS duration,
    status,
    SUBSTR(additional_info, 1, 50) AS error_info
FROM dba_scheduler_job_run_details
WHERE
    job_name LIKE 'P1RDS%'
ORDER BY actual_start_date DESC FETCH FIRST 10 ROWS ONLY;


PROMPT
PROMPT ============================================================
PROMPT  [9] CONTENTION CHECK  (lock/wait events on SYSAUX sessions)
PROMPT ============================================================

PROMPT
PROMPT -- 9a. System-wide top 5 wait events across all SYSAUX sessions:
PROMPT

COLUMN wait_event  FORMAT A45   HEADING 'Wait Event'
COLUMN cnt         FORMAT 9999  HEADING 'Sessions'
COLUMN max_wait    FORMAT 99999 HEADING 'MaxWait(s)'
COLUMN avg_wait    FORMAT 99999 HEADING 'AvgWait(s)'

SELECT
    w.event AS wait_event,
    COUNT(*) AS cnt,
    MAX(w.seconds_in_wait) AS max_wait,
    ROUND(AVG(w.seconds_in_wait)) AS avg_wait
FROM v$session s
    JOIN v$session_wait w ON w.sid = s.sid
WHERE
    s.module LIKE 'SYSAUX%'
    AND w.wait_class NOT IN(
        'Idle',
        'User I/O',
        'System I/O'
    )
GROUP BY
    w.event
ORDER BY cnt DESC, max_wait DESC FETCH FIRST 5 ROWS ONLY;

PROMPT (no rows = no contention)

PROMPT
PROMPT -- 9b. Per-job coordinator top wait (coordinator = session with detailed action):
PROMPT COLUMN coord_action FORMAT A45 HEADING 'Coordinator (Job Progress)' COLUMN coord_wait FORMAT A35 HEADING 'Wait Event' COLUMN wait_secs FORMAT 9999 HEADING 'Secs'

SELECT
    SUBSTR(s.action, 1, 45) AS coord_action,
    NVL (w.event, '(not waiting)') AS coord_wait,
    w.seconds_in_wait AS wait_secs
FROM v$session s
    LEFT JOIN v$session_wait w ON w.sid = s.sid
WHERE
    s.module = 'SYSAUX_BULK_CLEANUP'
    AND s.action LIKE 'DROP%ALL_OLD:%' -- coordinator has detailed action
ORDER BY w.seconds_in_wait DESC NULLS LAST;

-- =====================================================================
-- Section 10: Job Batch Configuration
-- =====================================================================

PROMPT
PROMPT ============================================================
PROMPT  [10] JOB BATCH CONFIG  (verify batch/max_batch per job)
PROMPT ============================================================

COLUMN jname      FORMAT A28    HEADING 'Job'
COLUMN batch_sz   FORMAT A15    HEADING 'Batch Size'
COLUMN max_batch  FORMAT A15    HEADING 'Max Batch'

SELECT
    job_name AS jname,
    NVL (
        REGEXP_SUBSTR(
            job_action,
            'p_batch_size\s*=>\s*([0-9]+)',
            1,
            1,
            'i',
            1
        ),
        '?'
    ) AS batch_sz,
    NVL (
        REGEXP_SUBSTR(
            job_action,
            'p_max_batch\s*=>\s*([0-9]+)',
            1,
            1,
            'i',
            1
        ),
        '?'
    ) AS max_batch
FROM dba_scheduler_jobs
WHERE
    job_name LIKE 'P1RDS_CLN_%'
ORDER BY job_name;

PROMPT PROMPT = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = PROMPT Done.Re - run script to refresh.PROMPT = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = = PROMPT