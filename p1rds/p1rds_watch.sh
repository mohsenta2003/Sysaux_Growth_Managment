#!/bin/ksh
# =====================================================================
# P1RDS SYSAUX Cleanup -- Live Monitor  (AIX/ksh compatible)
# Usage: chmod +x p1rds_watch.sh && ./p1rds_watch.sh
# Ctrl+C to stop
#
# Fast refresh (30s) : Jobs, batch progress, sessions, FRA
# Slow refresh (5min): Baseline count, SMB space, redo volume
# =====================================================================

FAST_SEC=30
SLOW_EVERY=10        # 10 x 30s = 5 minutes
SQLPLUS="sqlplus -S / as sysdba"
LOOP=0
DIV="+----------------------------------------------------------------------+"
HDR="| %-68s |"

run_fast() {
$SQLPLUS <<'SQL'
SET LINESIZE 160 PAGESIZE 0 FEEDBACK OFF HEADING OFF VERIFY OFF ECHO OFF TRIMOUT ON TRIMSPOOL ON

SELECT '  Job   : ' || RPAD(job_name,28) ||
       'Elapsed : ' || SUBSTR(TO_CHAR(elapsed_time),8,8) ||
       '  CPU : '   || SUBSTR(TO_CHAR(cpu_used),8,8)
FROM   dba_scheduler_running_jobs
WHERE  job_name LIKE 'P1RDS%'
ORDER BY job_name;

SELECT '  Batch : #' || LPAD(batch_seq,3,'0') ||
       '  Dropped : '  || LPAD(TO_CHAR(plans_dropped,  '999,999,999'),12) ||
       '  Remain : '   || LPAD(TO_CHAR(remaining_cnt,  '999,999,999'),12) ||
       '  Rate : '     || LPAD(TO_CHAR(ROUND(plans_dropped/NULLIF(elapsed_hours,0)),'999,999,999'),12) || '/hr' ||
       '  Elapsed : '  || LPAD(ROUND(elapsed_hours*60,0),5) || 'min'
FROM   sysaux_spm_report_log
WHERE  report_type = 'BULK_PROGRESS'
ORDER BY report_id DESC, batch_seq DESC
FETCH FIRST 3 ROWS ONLY;

SELECT '  Run   : ' || RPAD(NVL(bulk_status,'?'),10) ||
       'Cands : ' || LPAD(TO_CHAR(baselines_before,'999,999,999'),12) ||
       '  Dropped : ' || LPAD(TO_CHAR(plans_dropped,'999,999,999'),12) ||
       '  Done : ' || LPAD(TO_CHAR(ROUND(plans_dropped/NULLIF(baselines_before,0)*100,1),'990.0'),6) || '%'
FROM   sysaux_spm_report_log
WHERE  report_type = 'BULK_CLEANUP' AND parent_id IS NULL
ORDER BY report_id DESC
FETCH FIRST 1 ROW ONLY;

SELECT '  Sess  : action=' || RPAD(NVL(action,'none'),28) ||
       'PX_slaves : ' || TO_CHAR((SELECT COUNT(*)-1 FROM v$session WHERE module LIKE 'SYSAUX%')) ||
       '  Up : ' || last_call_et || 's'
FROM   v$session
WHERE  module = 'P1RDS_MASTER_CLEANUP' AND ROWNUM = 1;

SELECT '  FRA   : ' || LPAD(ROUND(space_used*100/NULLIF(space_limit,0),1),5) || '%' ||
       '  (' || LPAD(ROUND(space_used/1073741824,1),6) ||
       ' / ' || TRIM(TO_CHAR(ROUND(space_limit/1073741824,0),'9999')) || ' GB)' ||
       '  Dest1 : ' ||
       (SELECT RPAD(status,6) || CASE WHEN error IS NOT NULL THEN 'ERR: '||error ELSE 'OK' END
        FROM v$archive_dest WHERE dest_id=1 AND ROWNUM=1)
FROM   v$recovery_file_dest;

-- Contention: top 3 wait events across SYSAUX sessions (AIX ksh safe, no GROUPING SETS)
SELECT '  Wait  : ' || event ||
       '  sess=' || cnt ||
       '  max=' || max_sec || 's'
FROM (
  SELECT w.event, COUNT(*) cnt, MAX(w.seconds_in_wait) max_sec
  FROM   v$session s JOIN v$session_wait w ON w.sid = s.sid
  WHERE  s.module LIKE 'SYSAUX%'
    AND  w.wait_class NOT IN ('Idle','User I/O','System I/O')
  GROUP BY w.event
  ORDER BY COUNT(*) DESC
)
WHERE ROWNUM <= 3
UNION ALL
SELECT '  Wait  : none'
FROM DUAL
WHERE NOT EXISTS (
  SELECT 1 FROM v$session s JOIN v$session_wait w ON w.sid = s.sid
  WHERE  s.module LIKE 'SYSAUX%'
    AND  w.wait_class NOT IN ('Idle','User I/O','System I/O')
);
SQL
}

run_slow() {
$SQLPLUS <<'SQL'
SET LINESIZE 160 PAGESIZE 0 FEEDBACK OFF HEADING OFF VERIFY OFF ECHO OFF TRIMOUT ON TRIMSPOOL ON

SELECT '  Space : smb = ' ||
       TO_CHAR(ROUND(space_usage_kbytes/1024/1024,2),'990.00') || ' GB'
FROM   v$sysaux_occupants WHERE occupant_name = 'SQL_MANAGEMENT_BASE';

SELECT '  Redo  : ' ||
       TO_CHAR(ROUND(NVL(SUM(blocks*block_size),0)/1073741824,2),'990.00') || ' GB' ||
       '  in ' || COUNT(*) || ' archivelogs  (last 6h)'
FROM   v$archived_log
WHERE  completion_time >= SYSDATE - 6/24 AND standby_dest = 'NO';
SQL
}

# ── Main loop ─────────────────────────────────────────────────────────
while true; do
    clear
    NOW=$(date '+%Y-%m-%d  %H:%M:%S')
    SLOW_IN=$(( FAST_SEC * (SLOW_EVERY - LOOP % SLOW_EVERY) ))

    echo "$DIV"
    printf "|  P1RDS SYSAUX Monitor   %-20s  fast=%ss slow=%ss  |\n" \
           "$NOW" "$FAST_SEC" "$((FAST_SEC * SLOW_EVERY))"
    echo "$DIV"

    echo "|  -- Jobs & Progress (every ${FAST_SEC}s)                                    |"
    echo "$DIV"
    run_fast

    if [ $(( LOOP % SLOW_EVERY )) -eq 0 ]; then
        echo ""
        echo "$DIV"
        echo "|  -- Storage Metrics (every $((FAST_SEC * SLOW_EVERY))s)                              |"
        echo "$DIV"
        run_slow
    fi

    LOOP=$(( LOOP + 1 ))
    echo ""
    echo "$DIV"
    printf "  Next refresh in %ss   (loop #%s)   next slow check in ~%ss   Ctrl+C to stop\n" \
           "$FAST_SEC" "$LOOP" "$SLOW_IN"
    sleep "$FAST_SEC"
done
