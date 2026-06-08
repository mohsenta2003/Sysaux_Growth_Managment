-- =====================================================================
-- PAFPADM SYSAUX Cleanup — Master Sequencing Job  (v3 Smart PGA)
-- =====================================================================
-- Fix for ORA-04036 (PGA out of memory):
--   The orchestration logic now actively polls V$PGASTAT. It will
--   only launch jobs if PGA < 75% and limits max concurrency to 3.
--   If PGA spikes > 90%, it defers to the graceful stop inside the package.
--
-- Prerequisites:
--   @pafpadm_cleanup_jobs.sql must be run first (registers the 11 jobs).
--
-- Usage:
--   sqlplus / as sysdba
--   @pafpadm_master_job.sql
--   EXEC DBMS_SCHEDULER.RUN_JOB('PAFPADM_MASTER_CLEANUP', use_current_session => FALSE);
--
-- To monitor:
--   SELECT job_name, elapsed_time FROM dba_scheduler_running_jobs WHERE job_name = 'PAFPADM_MASTER_CLEANUP';
--   SELECT module, action FROM v$session WHERE module = 'PAFPADM_MASTER_CLEANUP';
-- =====================================================================


-- ---------------------------------------------------------------
-- MAINTENANCE WINDOW CONFIGURATION
-- CUTOFF_HOUR: DB server hour (CDT) when all jobs must stop.
--   Default: 6  → window is 00:00–06:00 CDT (standard window)
--   Example: 8  → window is 00:00–08:00 CDT (extended window)
--   Must match CUTOFF_HOUR in pafpadm_cleanup_jobs.sql
-- ---------------------------------------------------------------
DEFINE CUTOFF_HOUR = 6

-- =====================================================================
-- STEP 1: Create/replace the master cleanup procedure
-- =====================================================================

CREATE OR REPLACE PROCEDURE pafpadm_run_master_cleanup(
  -- ---------------------------------------------------------------
  -- MAINTENANCE WINDOW CONFIGURATION
  -- p_cutoff_hour: DB server hour (CDT) when all jobs must stop.
  -- ---------------------------------------------------------------
  p_cutoff_hour IN NUMBER DEFAULT 6
) AS

  -- ---------------------------------------------------------------
  -- Configuration
  -- ---------------------------------------------------------------
  l_end_time    CONSTANT DATE   := TRUNC(SYSDATE) + p_cutoff_hour/24
                                   + CASE WHEN SYSDATE >= TRUNC(SYSDATE) + p_cutoff_hour/24 THEN 1 ELSE 0 END;
  l_fra_limit   CONSTANT NUMBER := 85;
  l_poll_secs   CONSTANT NUMBER := 30;
  
  -- Smart PGA Limits
  l_max_jobs       CONSTANT NUMBER := 3;  -- maximum jobs to run at once
  l_pga_safe_pct   CONSTANT NUMBER := 75; -- only launch if PGA is below this

  -- All SPM cleanup jobs
  TYPE t_jobs IS TABLE OF VARCHAR2(50);
  l_spm_jobs    t_jobs := t_jobs(
    'PAFPADM_CLN_2018_2021_Q1',
    'PAFPADM_CLN_2021_Q2_Q3',
    'PAFPADM_CLN_2021_Q4_2022_Q1',
    'PAFPADM_CLN_2022_Q2_Q3',
    'PAFPADM_CLN_2022_Q4_2023_Q1',
    'PAFPADM_CLN_2023_Q2',
    'PAFPADM_CLN_2023_Q3_Q4',
    'PAFPADM_CLN_2024_Q1',
    'PAFPADM_CLN_2024_Q2_Q3',
    'PAFPADM_CLN_2024_Q4_2025_Q1',
    'PAFPADM_CLN_2025_OLDER'
  );

  -- ---------------------------------------------------------------
  -- State variables
  -- ---------------------------------------------------------------
  l_start_ts       DATE    := SYSDATE;
  l_elapsed        NUMBER;
  l_fra_pct        NUMBER;
  l_dest1_status   VARCHAR2(30);
  l_dest1_error    VARCHAR2(4000);
  l_running        NUMBER := 0;
  l_launched       NUMBER := 0;
  l_failed         NUMBER := 0;
  l_job            VARCHAR2(50);
  l_contention_cnt NUMBER := 0;
  l_job_to_stop    VARCHAR2(50);
  l_pga_pct        NUMBER := 0;
  l_job_launched   BOOLEAN;

  -- ---------------------------------------------------------------
  -- Helper: log a message with timestamp
  -- ---------------------------------------------------------------
  PROCEDURE log(p_msg VARCHAR2) IS
  BEGIN
    DBMS_OUTPUT.PUT_LINE('[' || TO_CHAR(SYSDATE,'HH24:MI:SS') || '] ' || p_msg);
  END;

  -- ---------------------------------------------------------------
  -- Helper: TRUE if server time is still before cutoff
  -- ---------------------------------------------------------------
  FUNCTION time_ok(p_buffer_hours NUMBER DEFAULT 0) RETURN BOOLEAN IS
  BEGIN
    RETURN SYSDATE < (l_end_time - p_buffer_hours/24);
  END;

  -- ---------------------------------------------------------------
  -- Helper: check FRA and archive dest1
  -- ---------------------------------------------------------------
  FUNCTION storage_ok RETURN BOOLEAN IS
    l_dest1_pct NUMBER := 0;
  BEGIN
    BEGIN
      SELECT ROUND(space_used * 100 / NULLIF(space_limit, 0), 1)
      INTO   l_fra_pct FROM v$recovery_file_dest;
    EXCEPTION WHEN OTHERS THEN l_fra_pct := 0; END;

    BEGIN
      SELECT NVL(ROUND(quota_used * 100 / NULLIF(quota_size, 0)), 0), UPPER(NVL(status,'VALID')), NVL(error,' ')
      INTO   l_dest1_pct, l_dest1_status, l_dest1_error
      FROM   v$archive_dest WHERE dest_id = 1 AND ROWNUM = 1;
    EXCEPTION WHEN OTHERS THEN
      l_dest1_pct := 0; l_dest1_status := 'VALID'; l_dest1_error := ' ';
    END;

    IF l_fra_pct >= l_fra_limit THEN
      log('STORAGE STOP: FRA at ' || l_fra_pct || '% (limit ' || l_fra_limit || '%).');
      RETURN FALSE;
    END IF;
    IF l_dest1_pct >= l_fra_limit THEN
      log('STORAGE STOP: dest1 at ' || l_dest1_pct || '% full (limit ' || l_fra_limit || '%).');
      RETURN FALSE;
    END IF;
    IF l_dest1_status != 'VALID' OR TRIM(l_dest1_error) IS NOT NULL THEN
      log('STORAGE STOP: dest1 STATUS=' || l_dest1_status || ' ERROR=[' || TRIM(l_dest1_error) || '].');
      RETURN FALSE;
    END IF;
    RETURN TRUE;
  END;

  -- ---------------------------------------------------------------
  -- Helper: TRUE if job SUCCEEDED in any prior scheduler run
  -- ---------------------------------------------------------------
  FUNCTION already_done(p_job VARCHAR2) RETURN BOOLEAN IS
    l_cnt NUMBER;
  BEGIN
    SELECT COUNT(*) INTO l_cnt FROM dba_scheduler_job_run_details
    WHERE  job_name = p_job AND status = 'SUCCEEDED';
    RETURN l_cnt > 0;
  END;

  -- ---------------------------------------------------------------
  -- Helper: TRUE if job is CURRENTLY running
  -- ---------------------------------------------------------------
  FUNCTION is_running(p_job VARCHAR2) RETURN BOOLEAN IS
    l_cnt NUMBER;
  BEGIN
    SELECT COUNT(*) INTO l_cnt FROM dba_scheduler_running_jobs
    WHERE  job_name = p_job;
    RETURN l_cnt > 0;
  END;

  -- ---------------------------------------------------------------
  -- Helper: Get current PGA usage as a percentage of the limit
  -- ---------------------------------------------------------------
  FUNCTION get_pga_pct RETURN NUMBER IS
    l_limit NUMBER;
    l_alloc NUMBER;
  BEGIN
    BEGIN
      SELECT TO_NUMBER(value) INTO l_limit FROM v$parameter WHERE name = 'pga_aggregate_limit';
      SELECT value INTO l_alloc FROM v$pgastat WHERE name = 'total PGA allocated';
      IF l_limit > 0 THEN
        RETURN ROUND((l_alloc / l_limit) * 100, 1);
      END IF;
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
    RETURN 0;
  END;

  -- ---------------------------------------------------------------
  -- Helper: check for DML contention across parallel SYSAUX sessions
  -- ---------------------------------------------------------------
  FUNCTION contention_level RETURN NUMBER IS
    l_cnt NUMBER := 0;
  BEGIN
    SELECT COUNT(*) INTO l_cnt
    FROM   v$session s
    WHERE  s.module LIKE 'SYSAUX%'
      AND  s.state   = 'WAITING'
      AND  s.seconds_in_wait > 10
      AND  s.wait_class NOT IN ('Idle', 'User I/O', 'System I/O');
    RETURN l_cnt;
  EXCEPTION WHEN OTHERS THEN RETURN 0;
  END;

  -- ---------------------------------------------------------------
  -- Helper: pick youngest running job for contention/PGA relief
  -- ---------------------------------------------------------------
  FUNCTION youngest_running_job RETURN VARCHAR2 IS
    l_name VARCHAR2(50);
  BEGIN
    SELECT r.job_name INTO l_name
    FROM   dba_scheduler_running_jobs r
    JOIN   v$session s ON s.sid = r.session_id
    WHERE  r.job_name LIKE 'PAFPADM_CLN_%'
    ORDER BY s.logon_time DESC
    FETCH FIRST 1 ROW ONLY;
    RETURN l_name;
  EXCEPTION WHEN OTHERS THEN
    BEGIN
      SELECT job_name INTO l_name FROM dba_scheduler_running_jobs
      WHERE  job_name LIKE 'PAFPADM_CLN_%' AND ROWNUM = 1;
      RETURN l_name;
    EXCEPTION WHEN OTHERS THEN RETURN NULL;
    END;
  END;

  -- ---------------------------------------------------------------
  -- Helper: stop all running PAFPADM_CLN_% jobs gracefully
  -- ---------------------------------------------------------------
  PROCEDURE stop_all_spm IS
  BEGIN
    FOR j IN (SELECT job_name FROM dba_scheduler_running_jobs
              WHERE  job_name LIKE 'PAFPADM_CLN_%') LOOP
      BEGIN
        DBMS_SCHEDULER.STOP_JOB(j.job_name, force => FALSE);
        log('STOPPED: ' || j.job_name);
      EXCEPTION WHEN OTHERS THEN
        log('Could not stop ' || j.job_name || ': ' || SQLERRM);
      END;
    END LOOP;
  END;

BEGIN
  log('=== PAFPADM MASTER CLEANUP STARTED - SMART PGA MODE ===');
  log('Cutoff: ' || LPAD(TO_CHAR(p_cutoff_hour),2,'0') || ':00, Max Concurrent: ' || l_max_jobs || ', Traffic Light PGA: <' || l_pga_safe_pct || '%');
  
  DBMS_APPLICATION_INFO.SET_MODULE('PAFPADM_MASTER_CLEANUP', 'INITIALIZING');

  IF NOT time_ok THEN
    log('ABORT: Server time ' || TO_CHAR(SYSDATE,'HH24:MI') || ' is at or past cutoff.');
    RETURN;
  END IF;

  IF NOT storage_ok THEN
    log('WARNING: Storage limit already reached before launch. Waiting for backup...');
  END IF;

  -- ---------------------------------------------------------------
  -- DYNAMIC ORCHESTRATION LOOP
  -- ---------------------------------------------------------------
  LOOP
    -- 1. Window closing check
    IF NOT time_ok(p_buffer_hours => 0.1) THEN
      log('WINDOW CLOSING: Stopping all jobs gracefully.');
      stop_all_spm;
      DBMS_SESSION.SLEEP(15);
      log('All jobs stopped. Resume next window.');
      RETURN;
    END IF;

    -- 2. Storage alarm check (Wait, don't exit!)
    IF NOT storage_ok THEN
      IF l_running > 0 THEN
        log('STORAGE LIMIT HIT: Stopping running jobs and waiting for space...');
        stop_all_spm;
      END IF;
      DBMS_SESSION.SLEEP(l_poll_secs);
      CONTINUE; -- Skip launching new jobs, wait for backup to clear FRA
    END IF;

    -- 3. Get current running jobs and PGA usage
    SELECT COUNT(*) INTO l_running FROM dba_scheduler_running_jobs WHERE job_name LIKE 'PAFPADM_CLN_%';
    l_pga_pct := get_pga_pct;

    DBMS_APPLICATION_INFO.SET_MODULE(
      'PAFPADM_MASTER', 
      l_running || '/' || l_max_jobs || ' jobs | PGA: ' || l_pga_pct || '% | Elapsed: ' || ROUND((SYSDATE - l_start_ts)*24*60) || 'm'
    );

    -- 4. [Emergency Brake removed: we now rely completely on the Batch Loop for graceful PGA stops]

    -- 5. CONTENTION REDUCTION
    l_contention_cnt := contention_level;
    IF l_contention_cnt >= 3 AND l_running > 1 THEN
      l_job_to_stop := youngest_running_job;
      IF l_job_to_stop IS NOT NULL THEN
        log('CONTENTION: ' || l_contention_cnt || ' sessions waiting. Stopping ' || l_job_to_stop);
        BEGIN
          DBMS_SCHEDULER.STOP_JOB(l_job_to_stop, force => FALSE);
          l_running := l_running - 1;
        EXCEPTION WHEN OTHERS THEN NULL; END;
      END IF;
    END IF;

    -- 6. DYNAMIC LAUNCH (Scale up if safe)
    l_job_launched := FALSE;
    IF l_pga_pct < l_pga_safe_pct AND l_running < l_max_jobs AND l_contention_cnt < 3 THEN
      FOR i IN 1 .. l_spm_jobs.COUNT LOOP
        l_job := l_spm_jobs(i);
        IF NOT already_done(l_job) AND NOT is_running(l_job) THEN
           BEGIN
             DBMS_SCHEDULER.RUN_JOB(l_job, use_current_session => FALSE);
             log('LAUNCHED: ' || l_job || ' (PGA was ' || l_pga_pct || '%, Running: ' || (l_running + 1) || '/' || l_max_jobs || ')');
             l_launched := l_launched + 1;
             l_running := l_running + 1;
             l_job_launched := TRUE;
             EXIT; -- Only launch one per 30s cycle to let PGA settle
           EXCEPTION WHEN OTHERS THEN
             log('ERROR launching ' || l_job || ': ' || SQLERRM);
           END;
        END IF;
      END LOOP;
    END IF;

    -- 7. Exit condition (All jobs completed/none running)
    IF NOT l_job_launched AND l_running = 0 THEN
      -- Double check we didn't just miss a launch because of a temporary PGA spike
      IF l_pga_pct < l_pga_safe_pct THEN
         log('No more jobs to launch and none running. Exiting SPM phase.');
         EXIT;
      END IF;
    END IF;

    -- 8. Log Failures
    FOR j IN (
      SELECT job_name, SUBSTR(additional_info,1,80) AS err
      FROM   dba_scheduler_job_run_details
      WHERE  job_name LIKE 'PAFPADM_CLN_%'
        AND  status = 'FAILED'
        AND  actual_start_date >= TRUNC(l_start_ts, 'MI') - 1/1440
    ) LOOP
      log('FAILED: ' || j.job_name || ' — ' || j.err);
      l_failed := l_failed + 1;
    END LOOP;

    DBMS_SESSION.SLEEP(l_poll_secs);
  END LOOP;

  l_elapsed := ROUND((SYSDATE - l_start_ts) * 24, 2);
  log('All SPM jobs complete. Elapsed: ' || l_elapsed || 'h. Failed: ' || l_failed);

  log('=== PAFPADM MASTER CLEANUP FINISHED. Total elapsed: ' || l_elapsed || 'h ===');
  DBMS_APPLICATION_INFO.SET_MODULE(NULL, NULL);

END pafpadm_run_master_cleanup;
/

SHOW ERRORS PROCEDURE pafpadm_run_master_cleanup;

PROMPT
PROMPT [STEP 1] Procedure PAFPADM_RUN_MASTER_CLEANUP created.
PROMPT

-- =====================================================================
-- STEP 2: Create the scheduler job
-- =====================================================================

BEGIN
  BEGIN DBMS_SCHEDULER.DROP_JOB('PAFPADM_MASTER_CLEANUP', force => TRUE);
  EXCEPTION WHEN OTHERS THEN NULL; END;

  DBMS_SCHEDULER.CREATE_JOB(
    job_name        => 'PAFPADM_MASTER_CLEANUP',
    job_type        => 'PLSQL_BLOCK',
    job_action      => 'BEGIN pafpadm_run_master_cleanup(p_cutoff_hour => &CUTOFF_HOUR); END;',
    start_date      => TRUNC(NEXT_DAY(SYSDATE, 'SATURDAY')),
    repeat_interval => 'FREQ=WEEKLY; BYDAY=SAT; BYHOUR=0; BYMINUTE=0; BYSECOND=0',
    enabled         => TRUE,
    auto_drop       => FALSE,
    comments        => 'Master orchestrator for SYSAUX SPM Cleanup (Every Saturday at Midnight)'
  );
END;
/

PROMPT
PROMPT ===================================================================
PROMPT  PAFPADM_MASTER_CLEANUP job created (SMART PGA MODE ENABLED).
PROMPT ===================================================================
PROMPT
