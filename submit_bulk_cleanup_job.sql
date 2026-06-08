SET DEFINE ON
-- =====================================================================
-- Submit bulk_cleanup as a DBMS_SCHEDULER job (Year-by-Year + Shrink)
-- =====================================================================
-- Auto-detects the year range from actual baseline data.
-- Loops oldest-first, skipping years with no baselines.
-- After all years complete, runs a single SHRINK pass.
-- FRA and max-hours safety checks apply to EACH year's drop.
-- If a safety stop triggers, the job exits — re-run to resume.
--
-- Usage: Adjust the parameters below, then run:
--   sqlplus / as sysdba @submit_bulk_cleanup_job.sql
--
-- NOTE: DBMS_OUTPUT is not captured in scheduler jobs.
-- Monitor progress using the queries at the bottom of this script.
-- =====================================================================

-- =====================
-- PARAMETERS: Adjust these before running
-- =====================
-- Target:  NOT_ACCEPTED | NEVER_EXECUTED | ALL_STALE | ALL_OLD
-- Safety:  FRA% threshold (0=disable), max hours PER YEAR (NULL=unlimited, 24=multi-week)
DEFINE JOB_TARGET    = 'NOT_ACCEPTED'
DEFINE JOB_BATCH     = 1000
DEFINE JOB_FRA_PCT   = 85
DEFINE JOB_MAX_HOURS = 24
DEFINE JOB_NAME      = 'SYSAUX_BULK_CLEANUP'

-- =====================
-- DROP EXISTING JOB (if re-submitting)
-- =====================
BEGIN
  DBMS_SCHEDULER.DROP_JOB(job_name => '&JOB_NAME', force => TRUE);
EXCEPTION WHEN OTHERS THEN NULL;
END;
/

-- =====================
-- CREATE AND START JOB
-- =====================
BEGIN
  DBMS_SCHEDULER.CREATE_JOB(
    job_name        => '&JOB_NAME',
    job_type        => 'PLSQL_BLOCK',
    job_action      => q'[
      DECLARE
        l_current_year  NUMBER := EXTRACT(YEAR FROM SYSDATE);
        l_oldest_year   NUMBER;
        l_newest_year   NUMBER;
        l_before_months NUMBER;
        l_after_months  NUMBER;
        l_fra_pct       NUMBER := 0;
        l_cnt           NUMBER := 0;
      BEGIN
        ---------------------------------------------------------------
        -- Auto-detect the year range from actual baseline data
        ---------------------------------------------------------------
        DBMS_APPLICATION_INFO.SET_MODULE('SYSAUX_BULK_CLEANUP', 'detecting year range');
        BEGIN
          SELECT MIN(EXTRACT(YEAR FROM created)),
                 MAX(EXTRACT(YEAR FROM created))
            INTO l_oldest_year, l_newest_year
            FROM sys.sqlobj$auxdata
           WHERE obj_type = 2;
        EXCEPTION WHEN OTHERS THEN
          l_oldest_year := l_current_year - 15;
          l_newest_year := l_current_year;
        END;

        IF l_oldest_year IS NULL THEN
          RETURN;   -- no baselines exist
        END IF;

        ---------------------------------------------------------------
        -- Phase 1: Year-by-year DROP_ONLY (oldest first)
        ---------------------------------------------------------------
        FOR y IN l_oldest_year .. l_newest_year LOOP
          l_after_months  := (l_current_year - y) * 12;      -- start of year y
          l_before_months := (l_current_year - y - 1) * 12;  -- start of year y+1

          -- Skip future windows
          IF l_before_months < 0 THEN EXIT; END IF;
          IF l_before_months < 1 THEN l_before_months := 1; END IF;

          -- Quick check: any baselines created in year y?
          SELECT COUNT(*) INTO l_cnt FROM (
            SELECT 1 FROM sys.sqlobj$auxdata
             WHERE obj_type = 2
               AND created >= ADD_MONTHS(SYSDATE, -l_after_months)
               AND created <  ADD_MONTHS(SYSDATE, -l_before_months)
               AND ROWNUM = 1
          );
          IF l_cnt = 0 THEN
            CONTINUE;   -- no baselines this year, skip
          END IF;

          -- FRA check before starting a new year
          DBMS_APPLICATION_INFO.SET_ACTION('Year ' || y || ': starting DROP_ONLY');
          BEGIN
            SELECT ROUND(space_used*100/NULLIF(space_limit,0))
              INTO l_fra_pct FROM v$recovery_file_dest WHERE ROWNUM = 1;
          EXCEPTION WHEN OTHERS THEN l_fra_pct := 0; END;

          IF &JOB_FRA_PCT > 0 AND l_fra_pct >= &JOB_FRA_PCT THEN
            RETURN;   -- safety stop, re-run later to resume
          END IF;

          sysaux_spm_admin_pkg.bulk_cleanup(
            p_mode                  => 'DROP_ONLY',
            p_target                => '&JOB_TARGET',
            p_created_before_months => l_before_months,
            p_created_after_months  => l_after_months,
            p_batch_size            => &JOB_BATCH,
            p_max_fra_pct           => &JOB_FRA_PCT,
            p_max_hours             => &JOB_MAX_HOURS
          );
        END LOOP;

        ---------------------------------------------------------------
        -- Phase 2: SHRINK once after all drops complete
        ---------------------------------------------------------------
        BEGIN
          SELECT ROUND(space_used*100/NULLIF(space_limit,0))
            INTO l_fra_pct FROM v$recovery_file_dest WHERE ROWNUM = 1;
        EXCEPTION WHEN OTHERS THEN l_fra_pct := 0; END;

        IF &JOB_FRA_PCT = 0 OR l_fra_pct < &JOB_FRA_PCT THEN
          DBMS_APPLICATION_INFO.SET_ACTION('Phase 2: SHRINK');
          sysaux_spm_admin_pkg.bulk_cleanup(
            p_mode                  => 'DROP_AND_SHRINK',
            p_target                => '&JOB_TARGET',
            p_created_before_months => 0,
            p_created_after_months  => NULL,
            p_batch_size            => &JOB_BATCH,
            p_max_fra_pct           => &JOB_FRA_PCT,
            p_max_hours             => NULL
          );
        END IF;
        DBMS_APPLICATION_INFO.SET_MODULE(NULL, NULL);
      END;
    ]',
    enabled         => TRUE,
    auto_drop       => FALSE,
    comments        => 'Bulk cleanup: &JOB_TARGET auto-detect years + shrink, fra_limit=&JOB_FRA_PCT%'
  );
END;
/

PROMPT
PROMPT Job &JOB_NAME submitted.
PROMPT Year range auto-detected from actual baseline data (empty years skipped).
PROMPT FRA safety threshold: &JOB_FRA_PCT%  |  Max hours per year: &JOB_MAX_HOURS
PROMPT

-- =====================
-- MONITORING QUERIES (run these in a separate session)
-- =====================

PROMPT === Check if job is running ===
SELECT job_name, state, run_count, last_start_date, next_run_date
FROM   dba_scheduler_jobs
WHERE  job_name = '&JOB_NAME';

PROMPT
PROMPT === Copy/paste these queries to monitor in another session: ===
PROMPT
PROMPT -- 1. PROGRESS SUMMARY (parent rows — one per run):
PROMPT SELECT report_id, report_date, bulk_status, bulk_target,
PROMPT        baselines_before AS total_before, plans_dropped,
PROMPT        remaining_cnt AS remaining,
PROMPT        ROUND(plans_dropped / NULLIF(baselines_before,0) * 100, 1) AS pct_done,
PROMPT        elapsed_hours, fra_pct,
PROMPT        ROUND(space_before_mb/1024, 2) AS gb_before,
PROMPT        ROUND(space_after_mb/1024, 2)  AS gb_after,
PROMPT        stop_reason, last_update
PROMPT FROM   sysaux_spm_report_log
PROMPT WHERE  report_type = 'BULK_CLEANUP' AND parent_id IS NULL
PROMPT ORDER BY report_id DESC FETCH FIRST 5 ROWS ONLY;
PROMPT
PROMPT -- 2. BATCH-BY-BATCH TRAIL (shows each batch — how many dropped, how many remain):
PROMPT SELECT batch_seq, last_update, batch_dropped AS this_batch,
PROMPT        plans_dropped AS cumulative, remaining_cnt AS remaining,
PROMPT        elapsed_hours, fra_pct
PROMPT FROM   sysaux_spm_report_log
PROMPT WHERE  report_type = 'BULK_PROGRESS'
PROMPT   AND  parent_id = (SELECT MAX(report_id) FROM sysaux_spm_report_log WHERE report_type='BULK_CLEANUP' AND parent_id IS NULL)
PROMPT ORDER BY batch_seq DESC FETCH FIRST 20 ROWS ONLY;
PROMPT
PROMPT -- 2. LIVE SESSION INFO (V$SESSION — shows current action):
PROMPT SELECT module, action, client_info FROM v$session WHERE module = 'SYSAUX_BULK_CLEANUP';
PROMPT
PROMPT -- 3. Is the job still running?
PROMPT SELECT job_name, elapsed_time, cpu_used FROM dba_scheduler_running_jobs WHERE job_name = 'SYSAUX_BULK_CLEANUP';
PROMPT
PROMPT -- 4. Watch baseline count decrease (run every few minutes):
PROMPT SELECT COUNT(*) AS total_baselines FROM SYS.SQLOBJ$ WHERE obj_type = 2;
PROMPT
PROMPT -- 5. Watch not-accepted count decrease:
PROMPT SELECT COUNT(*) AS not_accepted FROM SYS.SQLOBJ$ WHERE obj_type = 2 AND BITAND(flags, 2) = 0;
PROMPT
PROMPT -- 6. Check SMB space (updates after COMMIT batches):
PROMPT SELECT ROUND(space_usage_kbytes/1024/1024, 2) AS smb_gb FROM v$sysaux_occupants WHERE occupant_name = 'SQL_MANAGEMENT_BASE';
PROMPT
PROMPT -- 7. Job completion / history:
PROMPT SELECT job_name, status, actual_start_date, run_duration, additional_info FROM dba_scheduler_job_run_details WHERE job_name = 'SYSAUX_BULK_CLEANUP' ORDER BY actual_start_date DESC FETCH FIRST 5 ROWS ONLY;
PROMPT
PROMPT -- 8. Archive log generation rate:
PROMPT SELECT TRUNC(completion_time, 'HH') AS hr, COUNT(*) AS logs, ROUND(SUM(blocks*block_size)/1024/1024/1024,1) AS gb FROM v$archived_log WHERE completion_time > SYSDATE-1 GROUP BY TRUNC(completion_time, 'HH') ORDER BY 1;
PROMPT
PROMPT -- 9. Kill the job if needed:
PROMPT -- EXEC DBMS_SCHEDULER.STOP_JOB(job_name => 'SYSAUX_BULK_CLEANUP', force => TRUE);
