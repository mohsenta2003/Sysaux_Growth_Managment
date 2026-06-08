-- =====================================================================
-- PAFPADM SYSAUX Cleanup — Pre-Window Baseline Snapshot
-- =====================================================================
-- Run this BEFORE starting cleanup to capture initial state
-- Save the output for comparison after cleanup completes
--
-- Usage:
--   sqlplus / as sysdba
--   @pafpadm_pre_window_baseline.sql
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
SELECT '/tmp/pafpadm_pre_baseline_' || TO_CHAR(SYSDATE, 'YYYYMMDD_HH24MISS') || '.log' AS spool_file
FROM dual;

SPOOL &spool_file_name

PROMPT =====================================================================
PROMPT PAFPADM SYSAUX Cleanup - Pre-Window Baseline Snapshot
PROMPT =====================================================================
PROMPT

SELECT 'Snapshot Time: ' || TO_CHAR(SYSDATE, 'YYYY-MM-DD HH24:MI:SS') AS info FROM dual;
SELECT 'Database: ' || name AS info FROM v$database;
SELECT 'Host: ' || host_name AS info FROM v$instance;

PROMPT
PROMPT =====================================================================
PROMPT [1] BASELINE COUNT
PROMPT =====================================================================

COLUMN total_baselines FORMAT 999,999,999 HEADING 'Total Baselines'
SELECT COUNT(*) AS total_baselines
FROM SYS.SQLOBJ$
WHERE obj_type = 2;

PROMPT
PROMPT =====================================================================
PROMPT [2] SYSAUX TABLESPACE USAGE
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
PROMPT [3] SMB SEGMENT SIZES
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
PROMPT [4] FRA STATUS
PROMPT =====================================================================

COLUMN space_limit_gb FORMAT 999,990.00 HEADING 'Limit (GB)'
COLUMN space_used_gb FORMAT 999,990.00 HEADING 'Used (GB)'
COLUMN space_reclaimable_gb FORMAT 999,990.00 HEADING 'Reclaimable (GB)'
COLUMN pct_used FORMAT 990.0 HEADING 'Used %'

SELECT
    ROUND(space_limit/1024/1024/1024, 2) AS space_limit_gb,
    ROUND(space_used/1024/1024/1024, 2) AS space_used_gb,
    ROUND(space_reclaimable/1024/1024/1024, 2) AS space_reclaimable_gb,
    ROUND(space_used * 100 / NULLIF(space_limit, 0), 1) AS pct_used
FROM v$recovery_file_dest;

PROMPT
PROMPT =====================================================================
PROMPT [5] PGA STATISTICS
PROMPT =====================================================================

COLUMN name FORMAT A40 HEADING 'Parameter'
COLUMN value_gb FORMAT 999,990.00 HEADING 'Value (GB)'

SELECT
    name,
    ROUND(value/1024/1024/1024, 2) AS value_gb
FROM v$pgastat
WHERE name IN ('aggregate PGA target parameter',
               'total PGA allocated',
               'maximum PGA allocated')
ORDER BY name;

PROMPT
PROMPT =====================================================================
PROMPT Baseline snapshot saved to: &spool_file_name
PROMPT =====================================================================

SPOOL OFF

SET FEEDBACK ON
SET VERIFY ON
