SET DEFINE OFF
CREATE OR REPLACE PACKAGE sysaux_spm_admin_pkg AS
  -- NOTE: For best results, enable SQL*Plus/SQLcl output with:
  --   SET SERVEROUTPUT ON
  -- This ensures all report output is visible in the command line.
  -- Main entry: run all (management + cleanup + optional AWR)
  -- p_include_awr: 'YES' to include AWR cleanup, 'NO' (default) for SPM only
  -- p_awr_months_to_keep: keep AWR snapshots newer than this (default 6)
  -- p_awr_mode: 'REPORT_ONLY', 'PURGE', or 'PURGE_AND_SHRINK'
  PROCEDURE run_all(
    p_cleanup_mode         IN VARCHAR2 DEFAULT 'REPORT_ONLY',
    p_exclude_autopurge_no IN VARCHAR2 DEFAULT 'YES',
    p_mgmt_mode            IN VARCHAR2 DEFAULT 'REPORT',
    p_retention_weeks      IN NUMBER   DEFAULT 26,
    p_space_budget_pct     IN NUMBER   DEFAULT 10,
    p_capture_schema       IN VARCHAR2 DEFAULT NULL,
    p_exclude_sql_like     IN VARCHAR2 DEFAULT NULL,
    p_include_awr          IN VARCHAR2 DEFAULT 'NO',
    p_awr_months_to_keep   IN NUMBER   DEFAULT 6,
    p_awr_mode             IN VARCHAR2 DEFAULT 'REPORT_ONLY'
  );

  PROCEDURE mgmt(
    p_mode             IN VARCHAR2 DEFAULT 'REPORT',
    p_retention_weeks  IN NUMBER   DEFAULT 26,
    p_space_budget_pct IN NUMBER   DEFAULT 10,
    p_capture_schema   IN VARCHAR2 DEFAULT NULL,
    p_exclude_sql_like IN VARCHAR2 DEFAULT NULL
  );

  PROCEDURE cleanup(
    p_mode                 IN VARCHAR2 DEFAULT 'REPORT_ONLY',
    p_exclude_autopurge_no IN VARCHAR2 DEFAULT 'YES'
  );

  -- AWR cleanup: purge old snapshots and optionally shrink tables
  -- p_mode: 'REPORT_ONLY' (default), 'PURGE', or 'PURGE_AND_SHRINK'
  -- p_months_to_keep: keep snapshots newer than this many months (default 6)
  PROCEDURE handle_awr_data(
    p_months_to_keep IN NUMBER   DEFAULT 6,
    p_mode           IN VARCHAR2 DEFAULT 'REPORT_ONLY'
  );

  -- AWR policy: set retention and snapshot interval
  -- p_retention_days: AWR retention period in days (default 180 = 6 months, max 100 years)
  -- p_interval_minutes: snapshot interval in minutes (default NULL = keep current, min 10)
  -- p_mode: 'REPORT_ONLY' (default) or 'APPLY'
  PROCEDURE set_awr_policy(
    p_retention_days    IN NUMBER   DEFAULT 180,
    p_interval_minutes  IN NUMBER   DEFAULT NULL,
    p_mode              IN VARCHAR2 DEFAULT 'REPORT_ONLY'
  );

  PROCEDURE report_all(p_spool_path IN VARCHAR2 DEFAULT NULL, p_detail_level IN VARCHAR2 DEFAULT 'SUMMARY');

  -- Bulk cleanup for very large SMB (500GB+)
  -- p_mode: 'REPORT_ONLY', 'DROP_ONLY', 'DROP_AND_SHRINK'
  -- p_target: 'NOT_ACCEPTED' (safe), 'NEVER_EXECUTED', 'ALL_STALE', 'ALL_OLD'
  -- p_created_before_months: drop baselines older than N months (default 6)
  -- p_created_after_months: only baselines newer than N months ago (NULL = no lower bound)
  --   Use both to create a time window, e.g. year-by-year cleanup
  -- p_batch_size: sql_handles per commit batch (default 1000)
  -- p_max_batch:  adaptive upper limit (NULL = fixed batch, set to enable adaptive sizing)
  -- p_max_fra_pct: stop if FRA usage exceeds this % (default 85, 0=disable)
  -- p_max_hours: stop after N hours (default NULL = unlimited)
  PROCEDURE bulk_cleanup(
    p_mode                  IN VARCHAR2 DEFAULT 'REPORT_ONLY',
    p_target                IN VARCHAR2 DEFAULT 'NOT_ACCEPTED',
    p_created_before_months IN NUMBER   DEFAULT 6,
    p_created_after_months  IN NUMBER   DEFAULT NULL,
    p_batch_size            IN NUMBER   DEFAULT 1000,
    p_max_batch             IN NUMBER   DEFAULT NULL,
    p_max_fra_pct           IN NUMBER   DEFAULT 85,
    p_max_pga_pct           IN NUMBER   DEFAULT 75,
    p_max_hours             IN NUMBER   DEFAULT NULL
  );
END sysaux_spm_admin_pkg;
/

CREATE OR REPLACE PACKAGE BODY sysaux_spm_admin_pkg AS

  PROCEDURE mgmt(
    p_mode             IN VARCHAR2 DEFAULT 'REPORT',
    p_retention_weeks  IN NUMBER   DEFAULT 26,
    p_space_budget_pct IN NUMBER   DEFAULT 10,
    p_capture_schema   IN VARCHAR2 DEFAULT NULL,
    p_exclude_sql_like IN VARCHAR2 DEFAULT NULL
  ) IS
  BEGIN
    sysaux_spm_mgmt_pkg.mgmnt(
      p_mode             => p_mode,
      p_retention_weeks  => p_retention_weeks,
      p_space_budget_pct => p_space_budget_pct,
      p_capture_schema   => p_capture_schema,
      p_exclude_sql_like => p_exclude_sql_like
    );
  END mgmt;

  PROCEDURE cleanup(
    p_mode                 IN VARCHAR2 DEFAULT 'REPORT_ONLY',
    p_exclude_autopurge_no IN VARCHAR2 DEFAULT 'YES'
  ) IS
  BEGIN
    sysaux_spm_mgmt_pkg.cleanup(
      p_mode                 => p_mode,
      p_exclude_autopurge_no => p_exclude_autopurge_no
    );
  END cleanup;

  PROCEDURE handle_awr_data(
    p_months_to_keep IN NUMBER   DEFAULT 6,
    p_mode           IN VARCHAR2 DEFAULT 'REPORT_ONLY'
  ) IS
    l_dbid             NUMBER;
    l_snap_count       NUMBER := 0;
    l_oldest_snap_id   NUMBER;
    l_cutoff_snap_id   NUMBER;
    l_cutoff_date      DATE;
    l_space_before_gb  NUMBER := 0;
    l_space_after_gb   NUMBER := 0;
    l_purged_count     NUMBER := 0;
    l_batch_low        NUMBER;
    l_batch_high       NUMBER;
    c_batch_size       CONSTANT NUMBER := 1000;
    l_mode             VARCHAR2(30) := UPPER(NVL(p_mode, 'REPORT_ONLY'));
  BEGIN
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('==== AWR DATA MANAGEMENT ====');
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('Mode: ' || l_mode);
    DBMS_OUTPUT.PUT_LINE('Months to Keep: ' || p_months_to_keep);
    DBMS_OUTPUT.PUT_LINE('');

    -- Get DBID
    SELECT dbid INTO l_dbid FROM v$database;

    -- Calculate cutoff date
    l_cutoff_date := ADD_MONTHS(SYSDATE, -p_months_to_keep);
    DBMS_OUTPUT.PUT_LINE('Cutoff Date: ' || TO_CHAR(l_cutoff_date, 'YYYY-MM-DD'));

    -- Get AWR space before
    BEGIN
      SELECT ROUND(space_usage_kbytes/1024/1024, 4)
        INTO l_space_before_gb
        FROM v$sysaux_occupants
       WHERE occupant_name = 'SM/AWR';
      DBMS_OUTPUT.PUT_LINE('AWR Space Before: ' || l_space_before_gb || ' GB');
    EXCEPTION WHEN OTHERS THEN
      DBMS_OUTPUT.PUT_LINE('-- Error reading AWR space: ' || SQLERRM);
    END;

    -- Count snapshots to purge
    BEGIN
      SELECT COUNT(*), MIN(snap_id)
        INTO l_snap_count, l_oldest_snap_id
        FROM DBA_HIST_SNAPSHOT
       WHERE dbid = l_dbid
         AND begin_interval_time < l_cutoff_date;
      DBMS_OUTPUT.PUT_LINE('Snapshots older than cutoff: ' || l_snap_count);
      DBMS_OUTPUT.PUT_LINE('Oldest Snapshot ID: ' || NVL(TO_CHAR(l_oldest_snap_id), 'N/A'));
    EXCEPTION WHEN OTHERS THEN
      DBMS_OUTPUT.PUT_LINE('-- Error counting snapshots: ' || SQLERRM);
    END;

    -- Find cutoff snapshot ID (newest snapshot before cutoff date)
    BEGIN
      SELECT MAX(snap_id)
        INTO l_cutoff_snap_id
        FROM DBA_HIST_SNAPSHOT
       WHERE dbid = l_dbid
         AND begin_interval_time < l_cutoff_date;
      DBMS_OUTPUT.PUT_LINE('Cutoff Snapshot ID: ' || NVL(TO_CHAR(l_cutoff_snap_id), 'N/A'));
    EXCEPTION WHEN OTHERS THEN
      DBMS_OUTPUT.PUT_LINE('-- Error finding cutoff snapshot: ' || SQLERRM);
    END;

    -- Purge if requested and there are snapshots to purge
    IF l_mode IN ('PURGE', 'PURGE_AND_SHRINK') AND l_snap_count > 0 AND l_oldest_snap_id IS NOT NULL AND l_cutoff_snap_id IS NOT NULL THEN
      DBMS_OUTPUT.PUT_LINE('');
      DBMS_OUTPUT.PUT_LINE('-- Purging AWR snapshots in batches (batch size: ' || c_batch_size || ')...');
      l_batch_low := l_oldest_snap_id;
      WHILE l_batch_low <= l_cutoff_snap_id LOOP
        l_batch_high := LEAST(l_batch_low + c_batch_size - 1, l_cutoff_snap_id);
        BEGIN
          DBMS_WORKLOAD_REPOSITORY.DROP_SNAPSHOT_RANGE(
            low_snap_id  => l_batch_low,
            high_snap_id => l_batch_high,
            dbid         => l_dbid
          );
          DBMS_OUTPUT.PUT_LINE('-- Purged snap range ' || l_batch_low || ' - ' || l_batch_high);
        EXCEPTION WHEN OTHERS THEN
          DBMS_OUTPUT.PUT_LINE('-- Error purging range ' || l_batch_low || '-' || l_batch_high || ': ' || SQLERRM);
        END;
        l_batch_low := l_batch_high + 1;
      END LOOP;
      l_purged_count := l_snap_count;
      DBMS_OUTPUT.PUT_LINE('-- Purged ' || l_purged_count || ' snapshots total.');

      -- Get AWR space after purge
      BEGIN
        SELECT ROUND(space_usage_kbytes/1024/1024, 4)
          INTO l_space_after_gb
          FROM v$sysaux_occupants
         WHERE occupant_name = 'SM/AWR';
        DBMS_OUTPUT.PUT_LINE('AWR Space After Purge: ' || l_space_after_gb || ' GB');
        DBMS_OUTPUT.PUT_LINE('Space Freed by Purge: ' || ROUND(l_space_before_gb - l_space_after_gb, 4) || ' GB');
      EXCEPTION WHEN OTHERS THEN
        DBMS_OUTPUT.PUT_LINE('-- Error reading AWR space after: ' || SQLERRM);
      END;
    ELSIF l_mode = 'REPORT_ONLY' THEN
      DBMS_OUTPUT.PUT_LINE('');
      DBMS_OUTPUT.PUT_LINE('-- REPORT_ONLY mode: No changes made.');
      DBMS_OUTPUT.PUT_LINE('-- To purge only:       p_mode => ''PURGE''');
      DBMS_OUTPUT.PUT_LINE('-- To purge and shrink: p_mode => ''PURGE_AND_SHRINK''');
    ELSIF l_mode IN ('PURGE', 'PURGE_AND_SHRINK') THEN
      DBMS_OUTPUT.PUT_LINE('');
      DBMS_OUTPUT.PUT_LINE('-- No snapshots to purge.');
    END IF;

    -- Shrink AWR tables if requested
    IF l_mode = 'PURGE_AND_SHRINK' THEN
      DBMS_OUTPUT.PUT_LINE('');
      DBMS_OUTPUT.PUT_LINE('-- Shrinking AWR tables to reclaim space...');
      BEGIN
        -- Shrink main AWR history tables
        FOR r IN (
          SELECT segment_name
          FROM dba_segments
          WHERE owner = 'SYS'
            AND segment_name LIKE 'WRH$%'
            AND segment_type = 'TABLE'
          ORDER BY bytes DESC
          FETCH FIRST 20 ROWS ONLY
        ) LOOP
          BEGIN
            EXECUTE IMMEDIATE 'ALTER TABLE SYS.' || r.segment_name || ' ENABLE ROW MOVEMENT';
            EXECUTE IMMEDIATE 'ALTER TABLE SYS.' || r.segment_name || ' SHRINK SPACE CASCADE';
            EXECUTE IMMEDIATE 'ALTER TABLE SYS.' || r.segment_name || ' DISABLE ROW MOVEMENT';
            DBMS_OUTPUT.PUT_LINE('   Shrunk: ' || r.segment_name);
          EXCEPTION WHEN OTHERS THEN
            DBMS_OUTPUT.PUT_LINE('   -- Could not shrink ' || r.segment_name || ': ' || SQLERRM);
          END;
        END LOOP;
        DBMS_OUTPUT.PUT_LINE('-- AWR table shrink complete.');
      EXCEPTION WHEN OTHERS THEN
        DBMS_OUTPUT.PUT_LINE('-- Error during AWR shrink: ' || SQLERRM);
      END;

      -- Get AWR space after shrink
      BEGIN
        SELECT ROUND(space_usage_kbytes/1024/1024, 4)
          INTO l_space_after_gb
          FROM v$sysaux_occupants
         WHERE occupant_name = 'SM/AWR';
        DBMS_OUTPUT.PUT_LINE('AWR Space After Shrink: ' || l_space_after_gb || ' GB');
        DBMS_OUTPUT.PUT_LINE('Total Space Reclaimed: ' || ROUND(l_space_before_gb - l_space_after_gb, 4) || ' GB');
      EXCEPTION WHEN OTHERS THEN
        DBMS_OUTPUT.PUT_LINE('-- Error reading AWR space after shrink: ' || SQLERRM);
      END;
    END IF;

    DBMS_OUTPUT.PUT_LINE('');
    DBMS_OUTPUT.PUT_LINE('============================================================');
  END handle_awr_data;

  PROCEDURE set_awr_policy(
    p_retention_days    IN NUMBER   DEFAULT 180,
    p_interval_minutes  IN NUMBER   DEFAULT NULL,
    p_mode              IN VARCHAR2 DEFAULT 'REPORT_ONLY'
  ) IS
    l_mode               VARCHAR2(30) := UPPER(NVL(p_mode, 'REPORT_ONLY'));
    l_current_retention  NUMBER;
    l_current_interval   NUMBER;
    l_new_retention_min  NUMBER;
    l_new_interval_min   NUMBER;
  BEGIN
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('==== AWR POLICY SETTINGS ====');
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('Mode: ' || l_mode);
    DBMS_OUTPUT.PUT_LINE('');

    -- Get current AWR settings
    BEGIN
      SELECT EXTRACT(DAY FROM retention),
             EXTRACT(HOUR FROM snap_interval)*60 + EXTRACT(MINUTE FROM snap_interval)
        INTO l_current_retention, l_current_interval
        FROM DBA_HIST_WR_CONTROL
       WHERE ROWNUM = 1;
      DBMS_OUTPUT.PUT_LINE('Current Settings:');
      DBMS_OUTPUT.PUT_LINE('  Retention:       ' || l_current_retention || ' days (' || ROUND(l_current_retention/30, 1) || ' months)');
      DBMS_OUTPUT.PUT_LINE('  Snap Interval:   ' || l_current_interval || ' minutes');
    EXCEPTION WHEN OTHERS THEN
      DBMS_OUTPUT.PUT_LINE('-- Error reading current AWR settings: ' || SQLERRM);
      RETURN;
    END;

    -- Calculate new values
    l_new_retention_min := p_retention_days * 24 * 60;  -- Convert days to minutes
    l_new_interval_min := NVL(p_interval_minutes, l_current_interval);

    DBMS_OUTPUT.PUT_LINE('');
    DBMS_OUTPUT.PUT_LINE('Requested Settings:');
    DBMS_OUTPUT.PUT_LINE('  Retention:       ' || p_retention_days || ' days (' || ROUND(p_retention_days/30, 1) || ' months)');
    IF p_interval_minutes IS NOT NULL THEN
      DBMS_OUTPUT.PUT_LINE('  Snap Interval:   ' || p_interval_minutes || ' minutes');
    ELSE
      DBMS_OUTPUT.PUT_LINE('  Snap Interval:   ' || l_current_interval || ' minutes (unchanged)');
    END IF;

    -- Validate inputs
    IF p_retention_days < 1 THEN
      DBMS_OUTPUT.PUT_LINE('');
      DBMS_OUTPUT.PUT_LINE('-- ERROR: Retention must be at least 1 day.');
      RETURN;
    END IF;
    IF p_interval_minutes IS NOT NULL AND p_interval_minutes < 10 THEN
      DBMS_OUTPUT.PUT_LINE('');
      DBMS_OUTPUT.PUT_LINE('-- ERROR: Snapshot interval must be at least 10 minutes.');
      RETURN;
    END IF;

    -- Apply changes if requested
    IF l_mode = 'APPLY' THEN
      DBMS_OUTPUT.PUT_LINE('');
      DBMS_OUTPUT.PUT_LINE('-- Applying AWR policy changes...');
      BEGIN
        DBMS_WORKLOAD_REPOSITORY.MODIFY_SNAPSHOT_SETTINGS(
          retention => l_new_retention_min,
          interval  => l_new_interval_min
        );
        DBMS_OUTPUT.PUT_LINE('-- AWR policy updated successfully.');

        -- Verify new settings
        SELECT EXTRACT(DAY FROM retention),
               EXTRACT(HOUR FROM snap_interval)*60 + EXTRACT(MINUTE FROM snap_interval)
          INTO l_current_retention, l_current_interval
          FROM DBA_HIST_WR_CONTROL
         WHERE ROWNUM = 1;
        DBMS_OUTPUT.PUT_LINE('');
        DBMS_OUTPUT.PUT_LINE('New Settings (verified):');
        DBMS_OUTPUT.PUT_LINE('  Retention:       ' || l_current_retention || ' days (' || ROUND(l_current_retention/30, 1) || ' months)');
        DBMS_OUTPUT.PUT_LINE('  Snap Interval:   ' || l_current_interval || ' minutes');
      EXCEPTION WHEN OTHERS THEN
        DBMS_OUTPUT.PUT_LINE('-- ERROR applying AWR settings: ' || SQLERRM);
      END;
    ELSE
      DBMS_OUTPUT.PUT_LINE('');
      DBMS_OUTPUT.PUT_LINE('-- REPORT_ONLY mode: No changes made.');
      DBMS_OUTPUT.PUT_LINE('-- To apply changes: p_mode => ''APPLY''');
    END IF;

    DBMS_OUTPUT.PUT_LINE('');
    DBMS_OUTPUT.PUT_LINE('============================================================');
  END set_awr_policy;

  PROCEDURE report_all(p_spool_path IN VARCHAR2 DEFAULT NULL, p_detail_level IN VARCHAR2 DEFAULT 'SUMMARY') IS
    l_baseline_count_before NUMBER := 0;
    l_baseline_count_after  NUMBER := 0;
    l_possible_drop_count   NUMBER := 0;
    l_msg                   VARCHAR2(4000);
    l_error_msg             VARCHAR2(4000);
    l_top_baselines        SYS_REFCURSOR;
    l_baseline_name        VARCHAR2(128);
    l_baseline_enabled     VARCHAR2(3);
    l_baseline_created     DATE;
    l_report_id            NUMBER;
    -- AWR variables
    l_awr_space_gb         NUMBER := 0;
    l_awr_snap_count       NUMBER := 0;
    l_awr_retention_days   NUMBER := 0;
    l_awr_interval_min     NUMBER := 0;
    l_awr_oldest_snap      DATE;
    l_awr_newest_snap      DATE;
    l_awr_baseline_count   NUMBER := 0;
    l_smb_space_gb         NUMBER := 0;
    l_disabled_count       NUMBER := 0;
    l_not_accepted_count   NUMBER := 0;
  BEGIN
    -- Optionally spool output if path provided (SQL*Plus context)
    IF p_spool_path IS NOT NULL THEN
      DBMS_OUTPUT.PUT_LINE('SPOOL ' || p_spool_path);
    END IF;

    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('==== SYSAUX SPM & AWR REPORT ====');
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('Report Date: ' || TO_CHAR(SYSDATE, 'YYYY-MM-DD HH24:MI:SS'));
    DBMS_OUTPUT.PUT_LINE('Detail Level: ' || NVL(p_detail_level, 'SUMMARY'));
    DBMS_OUTPUT.PUT_LINE('');

    -- ========== SYSAUX SPACE OVERVIEW ==========
    DBMS_OUTPUT.PUT_LINE('==== SYSAUX SPACE OVERVIEW ====');
    BEGIN
      FOR r IN (
        SELECT occupant_name, ROUND(space_usage_kbytes/1024/1024, 4) AS space_gb
        FROM v$sysaux_occupants
        WHERE occupant_name IN ('SQL_MANAGEMENT_BASE', 'SM/AWR')
        ORDER BY space_usage_kbytes DESC
      ) LOOP
        IF r.occupant_name = 'SQL_MANAGEMENT_BASE' THEN
          l_smb_space_gb := r.space_gb;
          DBMS_OUTPUT.PUT_LINE('  SQL Plan Baselines (SMB): ' || r.space_gb || ' GB');
        ELSIF r.occupant_name = 'SM/AWR' THEN
          l_awr_space_gb := r.space_gb;
          DBMS_OUTPUT.PUT_LINE('  AWR (SM/AWR):             ' || r.space_gb || ' GB');
        END IF;
      END LOOP;
    EXCEPTION WHEN OTHERS THEN
      DBMS_OUTPUT.PUT_LINE('  -- Error reading SYSAUX space: ' || SQLERRM);
    END;
    DBMS_OUTPUT.PUT_LINE('');

    -- ========== SQL PLAN BASELINES SECTION ==========
    DBMS_OUTPUT.PUT_LINE('==== SQL PLAN BASELINES ====');
    
    -- Baseline counts (query underlying table to avoid TEMP exhaustion on large DBs)
    BEGIN
      SELECT COUNT(*),
             NVL(SUM(CASE WHEN BITAND(flags, 1) = 0 THEN 1 ELSE 0 END), 0),
             NVL(SUM(CASE WHEN BITAND(flags, 2) = 0 THEN 1 ELSE 0 END), 0)
        INTO l_baseline_count_before, l_disabled_count, l_not_accepted_count
        FROM SYS.SQLOBJ$ WHERE obj_type = 2;
      l_possible_drop_count := l_disabled_count;
    EXCEPTION WHEN OTHERS THEN
      -- Fallback if direct table access fails
      BEGIN
        SELECT COUNT(*) INTO l_baseline_count_before FROM DBA_SQL_PLAN_BASELINES;
        SELECT COUNT(*) INTO l_possible_drop_count FROM DBA_SQL_PLAN_BASELINES WHERE ENABLED = 'NO';
        l_disabled_count := l_possible_drop_count;
      EXCEPTION WHEN OTHERS THEN
        l_baseline_count_before := -1;
        l_error_msg := 'Could not count baselines: ' || SQLERRM;
      END;
    END;
    DBMS_OUTPUT.PUT_LINE('  Total Baselines: ' || l_baseline_count_before);
    DBMS_OUTPUT.PUT_LINE('  Disabled:        ' || l_disabled_count);
    DBMS_OUTPUT.PUT_LINE('  Not Accepted:    ' || l_not_accepted_count);
    l_msg := '  Disabled (possible to drop): ' || l_possible_drop_count || ' baselines';
    DBMS_OUTPUT.PUT_LINE(l_msg);

    -- DETAILED: List top 10 baselines (by creation date)
    IF UPPER(p_detail_level) = 'DETAILED' THEN
      DBMS_OUTPUT.PUT_LINE('  -- Top 10 baselines (by CREATED):');
      BEGIN
        OPEN l_top_baselines FOR
          SELECT PLAN_NAME, ENABLED, CREATED
          FROM (
            SELECT PLAN_NAME, ENABLED, CREATED
            FROM DBA_SQL_PLAN_BASELINES
            ORDER BY CREATED DESC NULLS LAST
          ) WHERE ROWNUM <= 10;
        LOOP
          FETCH l_top_baselines INTO l_baseline_name, l_baseline_enabled, l_baseline_created;
          EXIT WHEN l_top_baselines%NOTFOUND;
          DBMS_OUTPUT.PUT_LINE('     ' || l_baseline_name || ' | Enabled: ' || l_baseline_enabled || ' | Created: ' || TO_CHAR(l_baseline_created, 'YYYY-MM-DD'));
        END LOOP;
        CLOSE l_top_baselines;
      EXCEPTION WHEN OTHERS THEN
        IF l_top_baselines%ISOPEN THEN CLOSE l_top_baselines; END IF;
        DBMS_OUTPUT.PUT_LINE('  -- Error listing baselines: ' || SQLERRM);
      END;
    END IF;
    DBMS_OUTPUT.PUT_LINE('');

    -- ========== AWR SECTION ==========
    DBMS_OUTPUT.PUT_LINE('==== AWR (AUTOMATIC WORKLOAD REPOSITORY) ====');
    
    -- AWR retention and interval settings
    BEGIN
      SELECT EXTRACT(DAY FROM retention),
             EXTRACT(HOUR FROM snap_interval) * 60 + EXTRACT(MINUTE FROM snap_interval)
        INTO l_awr_retention_days, l_awr_interval_min
        FROM DBA_HIST_WR_CONTROL
       WHERE ROWNUM = 1;
      DBMS_OUTPUT.PUT_LINE('  Retention:       ' || l_awr_retention_days || ' days');
      DBMS_OUTPUT.PUT_LINE('  Snap Interval:   ' || l_awr_interval_min || ' minutes');
    EXCEPTION WHEN OTHERS THEN
      DBMS_OUTPUT.PUT_LINE('  -- Error reading AWR settings: ' || SQLERRM);
    END;

    -- AWR snapshot count and date range
    BEGIN
      SELECT COUNT(*), MIN(begin_interval_time), MAX(end_interval_time)
        INTO l_awr_snap_count, l_awr_oldest_snap, l_awr_newest_snap
        FROM DBA_HIST_SNAPSHOT;
      DBMS_OUTPUT.PUT_LINE('  Snapshot Count:  ' || l_awr_snap_count);
      DBMS_OUTPUT.PUT_LINE('  Oldest Snapshot: ' || TO_CHAR(l_awr_oldest_snap, 'YYYY-MM-DD HH24:MI'));
      DBMS_OUTPUT.PUT_LINE('  Newest Snapshot: ' || TO_CHAR(l_awr_newest_snap, 'YYYY-MM-DD HH24:MI'));
    EXCEPTION WHEN OTHERS THEN
      DBMS_OUTPUT.PUT_LINE('  -- Error reading AWR snapshots: ' || SQLERRM);
    END;

    -- AWR baselines count
    BEGIN
      SELECT COUNT(*)
        INTO l_awr_baseline_count
        FROM DBA_HIST_BASELINE;
      DBMS_OUTPUT.PUT_LINE('  AWR Baselines:   ' || l_awr_baseline_count);
    EXCEPTION WHEN OTHERS THEN
      DBMS_OUTPUT.PUT_LINE('  -- Error reading AWR baselines: ' || SQLERRM);
    END;

    -- DETAILED: List AWR baselines
    IF UPPER(p_detail_level) = 'DETAILED' AND l_awr_baseline_count > 0 THEN
      DBMS_OUTPUT.PUT_LINE('  -- AWR Baselines:');
      BEGIN
        FOR r IN (
          SELECT baseline_name, baseline_type, 
                 TO_CHAR(start_snap_time, 'YYYY-MM-DD') AS start_dt,
                 TO_CHAR(end_snap_time, 'YYYY-MM-DD') AS end_dt
          FROM DBA_HIST_BASELINE
          WHERE ROWNUM <= 10
          ORDER BY start_snap_time DESC
        ) LOOP
          DBMS_OUTPUT.PUT_LINE('     ' || r.baseline_name || ' | Type: ' || r.baseline_type || ' | ' || r.start_dt || ' to ' || r.end_dt);
        END LOOP;
      EXCEPTION WHEN OTHERS THEN
        DBMS_OUTPUT.PUT_LINE('  -- Error listing AWR baselines: ' || SQLERRM);
      END;
    END IF;

    -- DETAILED: Top 5 largest AWR tables
    IF UPPER(p_detail_level) = 'DETAILED' THEN
      DBMS_OUTPUT.PUT_LINE('  -- Top 5 AWR tables by size:');
      BEGIN
        FOR r IN (
          SELECT segment_name, ROUND(bytes/1024/1024/1024, 4) AS size_gb
          FROM dba_segments
          WHERE owner = 'SYS'
            AND segment_name LIKE 'WR%$%'
          ORDER BY bytes DESC
          FETCH FIRST 5 ROWS ONLY
        ) LOOP
          DBMS_OUTPUT.PUT_LINE('     ' || RPAD(r.segment_name, 30) || ' ' || r.size_gb || ' GB');
        END LOOP;
      EXCEPTION WHEN OTHERS THEN
        DBMS_OUTPUT.PUT_LINE('  -- Error listing AWR tables: ' || SQLERRM);
      END;
    END IF;
    DBMS_OUTPUT.PUT_LINE('');

    -- ========== SIMULATED CLEANUP ==========
    DBMS_OUTPUT.PUT_LINE('==== SIMULATED CLEANUP ====');
    l_baseline_count_after := l_baseline_count_before - NVL(l_possible_drop_count, 0);
    DBMS_OUTPUT.PUT_LINE('  SPM Baselines after cleanup (simulated): ' || l_baseline_count_after);
    DBMS_OUTPUT.PUT_LINE('');

    -- Write to log table
    BEGIN
      SELECT SYSAUX_SPM_REPORT_LOG_SEQ.NEXTVAL INTO l_report_id FROM DUAL;
      INSERT INTO SYSAUX_SPM_REPORT_LOG
        (REPORT_ID, REPORT_DATE, BASELINES_BEFORE, BASELINES_AFTER, 
         SPACE_BEFORE_MB, POSSIBLE_DROP_COUNT, 
         AWR_OBJ_COUNT, AWR_SPACE_BEFORE_MB, DETAIL_LEVEL, ERROR_MSG)
      VALUES
        (l_report_id, SYSDATE, l_baseline_count_before, l_baseline_count_after,
         l_smb_space_gb, l_possible_drop_count,
         l_awr_snap_count, l_awr_space_gb, p_detail_level, l_error_msg);
      COMMIT;
      DBMS_OUTPUT.PUT_LINE('-- Report logged to SYSAUX_SPM_REPORT_LOG (ID: ' || l_report_id || ')');
    EXCEPTION WHEN OTHERS THEN
      DBMS_OUTPUT.PUT_LINE('-- Could not log report: ' || SQLERRM);
    END;

    -- ========== SUMMARY ==========
    DBMS_OUTPUT.PUT_LINE('');
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('==== SUMMARY ====');
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('  SQL Plan Baselines:  ' || NVL(l_baseline_count_before, 0) || ' total, ' || NVL(l_possible_drop_count, 0) || ' disabled');
    DBMS_OUTPUT.PUT_LINE('  SMB Space:           ' || NVL(l_smb_space_gb, 0) || ' GB');
    DBMS_OUTPUT.PUT_LINE('  AWR Snapshots:       ' || NVL(l_awr_snap_count, 0) || ' (Retention: ' || NVL(l_awr_retention_days, 0) || ' days)');
    DBMS_OUTPUT.PUT_LINE('  AWR Space:           ' || NVL(l_awr_space_gb, 0) || ' GB');
    DBMS_OUTPUT.PUT_LINE('  AWR Baselines:       ' || NVL(l_awr_baseline_count, 0));
    IF l_error_msg IS NOT NULL THEN
      DBMS_OUTPUT.PUT_LINE('  Errors/Warnings:     ' || l_error_msg);
    END IF;
    DBMS_OUTPUT.PUT_LINE('============================================================');

    IF p_spool_path IS NOT NULL THEN
      DBMS_OUTPUT.PUT_LINE('SPOOL OFF');
    END IF;
  END report_all;

  PROCEDURE run_all(
    p_cleanup_mode         IN VARCHAR2 DEFAULT 'REPORT_ONLY',
    p_exclude_autopurge_no IN VARCHAR2 DEFAULT 'YES',
    p_mgmt_mode            IN VARCHAR2 DEFAULT 'REPORT',
    p_retention_weeks      IN NUMBER   DEFAULT 26,
    p_space_budget_pct     IN NUMBER   DEFAULT 10,
    p_capture_schema       IN VARCHAR2 DEFAULT NULL,
    p_exclude_sql_like     IN VARCHAR2 DEFAULT NULL,
    p_include_awr          IN VARCHAR2 DEFAULT 'NO',
    p_awr_months_to_keep   IN NUMBER   DEFAULT 6,
    p_awr_mode             IN VARCHAR2 DEFAULT 'REPORT_ONLY'
  ) IS
  BEGIN
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('==== SYSAUX SPM ADMIN: RUN ALL ====');
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('Include AWR: ' || NVL(p_include_awr, 'NO'));
    DBMS_OUTPUT.PUT_LINE('');

    DBMS_OUTPUT.PUT_LINE('==== PHASE 1: SPM MANAGEMENT ====');
    mgmt(
      p_mode             => p_mgmt_mode,
      p_retention_weeks  => p_retention_weeks,
      p_space_budget_pct => p_space_budget_pct,
      p_capture_schema   => p_capture_schema,
      p_exclude_sql_like => p_exclude_sql_like
    );

    DBMS_OUTPUT.PUT_LINE('');
    DBMS_OUTPUT.PUT_LINE('==== PHASE 2: SPM CLEANUP ====');
    cleanup(
      p_mode                 => p_cleanup_mode,
      p_exclude_autopurge_no => p_exclude_autopurge_no
    );

    -- AWR cleanup if requested
    IF UPPER(NVL(p_include_awr, 'NO')) = 'YES' THEN
      DBMS_OUTPUT.PUT_LINE('');
      DBMS_OUTPUT.PUT_LINE('==== PHASE 3: AWR CLEANUP ====');
      handle_awr_data(
        p_months_to_keep => p_awr_months_to_keep,
        p_mode           => p_awr_mode
      );
    END IF;

    DBMS_OUTPUT.PUT_LINE('');
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('==== SYSAUX SPM ADMIN: DONE ====');
    DBMS_OUTPUT.PUT_LINE('============================================================');
  END run_all;

  PROCEDURE bulk_cleanup(
    p_mode                  IN VARCHAR2 DEFAULT 'REPORT_ONLY',
    p_target                IN VARCHAR2 DEFAULT 'NOT_ACCEPTED',
    p_created_before_months IN NUMBER   DEFAULT 6,
    p_created_after_months  IN NUMBER   DEFAULT NULL,
    p_batch_size            IN NUMBER   DEFAULT 1000,
    p_max_batch             IN NUMBER   DEFAULT NULL,
    p_max_fra_pct           IN NUMBER   DEFAULT 85,
    p_max_pga_pct           IN NUMBER   DEFAULT 75,
    p_max_hours             IN NUMBER   DEFAULT NULL
  ) IS
  BEGIN
    sysaux_spm_mgmt_pkg.bulk_cleanup(
      p_mode                  => p_mode,
      p_target                => p_target,
      p_created_before_months => p_created_before_months,
      p_created_after_months  => p_created_after_months,
      p_batch_size            => p_batch_size,
      p_max_batch             => p_max_batch,
      p_max_fra_pct           => p_max_fra_pct,
      p_max_pga_pct           => p_max_pga_pct,
      p_max_hours             => p_max_hours
    );
  END bulk_cleanup;

END sysaux_spm_admin_pkg;
/
