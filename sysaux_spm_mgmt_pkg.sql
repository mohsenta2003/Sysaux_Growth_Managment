
CREATE OR REPLACE PACKAGE sysaux_spm_mgmt_pkg AS
  -- Modes: 'REPORT_ONLY', 'DROP_ONLY', 'DROP_AND_SHRINK'
  PROCEDURE cleanup(
    p_mode                 IN VARCHAR2 DEFAULT 'REPORT_ONLY',
    p_exclude_autopurge_no IN VARCHAR2 DEFAULT 'YES'
  );

  -- Management: policy/thresholds, filters, autopurge
  PROCEDURE mgmnt(
    p_mode             IN VARCHAR2 DEFAULT 'REPORT',
    p_retention_weeks  IN NUMBER   DEFAULT 26,
    p_space_budget_pct IN NUMBER   DEFAULT 10,
    p_capture_schema   IN VARCHAR2 DEFAULT NULL,
    p_exclude_sql_like IN VARCHAR2 DEFAULT NULL
  );

  -- Bulk cleanup for very large SMB (500GB+)
  -- p_mode: 'REPORT_ONLY' (default), 'DROP_ONLY', 'DROP_AND_SHRINK'
  -- p_target: 'NOT_ACCEPTED' (safe), 'NEVER_EXECUTED', 'ALL_STALE', 'ALL_OLD'
  -- p_created_before_months: drop baselines created before N months ago (default 6)
  -- p_created_after_months: only drop baselines created after N months ago (default NULL = no lower bound)
  -- p_batch_size: starting batch size / minimum (default 1000)
  -- p_max_batch:  maximum batch size for adaptive sizing (default NULL = fixed, no adaptation)
  --   When set, batch grows toward p_max_batch when fast and shrinks when slow.
  --   Recommended: p_batch_size=>10000, p_max_batch=>500000
  -- p_max_fra_pct: stop if FRA usage exceeds this % (default 85, 0=disable check)
  -- p_max_hours: stop after this many hours (default NULL = unlimited)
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
END sysaux_spm_mgmt_pkg;
/

CREATE OR REPLACE PACKAGE BODY sysaux_spm_mgmt_pkg AS

  PROCEDURE cleanup(
    p_mode                 IN VARCHAR2 DEFAULT 'REPORT_ONLY',
    p_exclude_autopurge_no IN VARCHAR2 DEFAULT 'YES'
  )
  IS
    l_dropped     PLS_INTEGER := 0;
    l_rc          PLS_INTEGER := 0;
    l_total       NUMBER := 0;
    l_never_used  NUMBER := 0;
    l_disabled    NUMBER := 0;
  BEGIN
    -- Print output incrementally to avoid DBMS_OUTPUT buffer overflow (32KB limit)
    DBMS_OUTPUT.PUT_LINE('SYSAUX SPM Cleanup/Management Package');
    DBMS_OUTPUT.PUT_LINE('MODE: '||p_mode);
    DBMS_OUTPUT.PUT_LINE('EXCLUDE_AUTOPURGE_NO: '||p_exclude_autopurge_no);

    -- 1. Report SYSAUX space usage
    FOR r IN (
      SELECT occupant_name, occupant_desc, ROUND(space_usage_kbytes/1024/1024, 2) AS space_gb
      FROM   v$sysaux_occupants
      WHERE  occupant_name = 'SQL_MANAGEMENT_BASE'
    ) LOOP
      DBMS_OUTPUT.PUT_LINE('SYSAUX SMB: ' || TO_CHAR(r.space_gb) || ' GB');
    END LOOP;

    -- 2. Report baseline summary (underlying tables to avoid TEMP exhaustion)
    --    Note: "never used" not available from SQLOBJ$ alone; report flag-based counts instead
    BEGIN
      SELECT COUNT(*),
             NVL(SUM(CASE WHEN BITAND(flags, 1) = 0 THEN 1 ELSE 0 END), 0),
             NVL(SUM(CASE WHEN BITAND(flags, 2) = 0 THEN 1 ELSE 0 END), 0)
        INTO l_total, l_never_used, l_disabled
        FROM SYS.SQLOBJ$ WHERE obj_type = 2;
      DBMS_OUTPUT.PUT_LINE('Baselines: ' || l_total || ', Disabled: ' || l_disabled || ', Not accepted: ' || l_never_used);
    EXCEPTION WHEN OTHERS THEN
      DBMS_OUTPUT.PUT_LINE('Baseline summary error: ' || SQLERRM);
    END;

    -- 3. Drop candidates if requested (cursor = row-by-row, no TEMP issue)
    IF UPPER(p_mode) IN ('DROP_ONLY','DROP_AND_SHRINK') THEN
      FOR r IN (
        SELECT DISTINCT sql_handle
        FROM   dba_sql_plan_baselines
        WHERE  last_executed IS NULL
        AND    accepted = 'NO'
        AND    fixed    = 'NO'
        AND   (p_exclude_autopurge_no = 'NO' OR autopurge <> 'NO')
      ) LOOP
        l_rc := DBMS_SPM.DROP_SQL_PLAN_BASELINE(sql_handle => r.sql_handle, plan_name => NULL);
        l_dropped := l_dropped + NVL(l_rc,0);
        COMMIT;
        DBMS_OUTPUT.PUT_LINE('Dropped ' || l_rc || ' plans for SQL_HANDLE=' || r.sql_handle);
      END LOOP;
      DBMS_OUTPUT.PUT_LINE('Total dropped baselines: ' || l_dropped);
    ELSE
      DBMS_OUTPUT.PUT_LINE('MODE='||p_mode||' => skipping DROP.');
    END IF;

    -- 4. Shrink if requested
    IF UPPER(p_mode) = 'DROP_AND_SHRINK' THEN
      DBMS_OUTPUT.PUT_LINE('Proceeding with SHRINK of SMB objects...');
      -- Shrink each table independently with error handling
      FOR t IN (
        SELECT segment_name, ROUND(bytes/1024/1024/1024, 4) AS size_gb
        FROM dba_segments
        WHERE owner = 'SYS'
          AND segment_name IN ('SQL$','SQL$TEXT','SQLOBJ$','SQLOBJ$DATA','SQLOBJ$AUXDATA')
          AND segment_type = 'TABLE'
        ORDER BY bytes DESC
      ) LOOP
        BEGIN
          EXECUTE IMMEDIATE 'ALTER TABLE SYS.' || t.segment_name || ' ENABLE ROW MOVEMENT';
          EXECUTE IMMEDIATE 'ALTER TABLE SYS.' || t.segment_name || ' SHRINK SPACE CASCADE';
          EXECUTE IMMEDIATE 'ALTER TABLE SYS.' || t.segment_name || ' DISABLE ROW MOVEMENT';
          DBMS_OUTPUT.PUT_LINE('   Shrunk: ' || RPAD(t.segment_name, 20) || ' (was ' || t.size_gb || ' GB)');
        EXCEPTION WHEN OTHERS THEN
          DBMS_OUTPUT.PUT_LINE('   -- Could not shrink ' || t.segment_name || ': ' || SQLERRM);
        END;
      END LOOP;
      -- Shrink LOB segments independently
      DECLARE
        TYPE t_lob_rec IS RECORD (tbl VARCHAR2(30), col VARCHAR2(30));
        TYPE t_lob_tab IS TABLE OF t_lob_rec;
        l_lobs t_lob_tab := t_lob_tab();
      BEGIN
        l_lobs.EXTEND(7);
        l_lobs(1).tbl := 'SQL$';               l_lobs(1).col := 'SPARE2';
        l_lobs(2).tbl := 'SQL$TEXT';            l_lobs(2).col := 'SPARE2';
        l_lobs(3).tbl := 'SQL$TEXT';            l_lobs(3).col := 'SQL_TEXT';
        l_lobs(4).tbl := 'SQLOBJ$';             l_lobs(4).col := 'SPARE2';
        l_lobs(5).tbl := 'SQLOBJ$DATA';         l_lobs(5).col := 'COMP_DATA';
        l_lobs(6).tbl := 'SQLOBJ$DATA';         l_lobs(6).col := 'SPARE2';
        l_lobs(7).tbl := 'SQLOBJ$AUXDATA';      l_lobs(7).col := 'SPARE2';
        FOR i IN 1..l_lobs.COUNT LOOP
          BEGIN
            EXECUTE IMMEDIATE 'ALTER TABLE SYS.' || l_lobs(i).tbl || ' MODIFY LOB (' || l_lobs(i).col || ') (SHRINK SPACE CASCADE)';
            DBMS_OUTPUT.PUT_LINE('   LOB shrunk: ' || l_lobs(i).tbl || '.' || l_lobs(i).col);
          EXCEPTION WHEN OTHERS THEN
            DBMS_OUTPUT.PUT_LINE('   -- LOB skip: ' || l_lobs(i).tbl || '.' || l_lobs(i).col || ': ' || SQLERRM);
          END;
        END LOOP;
      END;
      DBMS_OUTPUT.PUT_LINE('SHRINK complete.');
    ELSE
      DBMS_OUTPUT.PUT_LINE('MODE='||p_mode||' => skipping SHRINK.');
    END IF;

    -- 5. After summary (underlying tables to avoid TEMP exhaustion)
    BEGIN
      SELECT COUNT(*),
             NVL(SUM(CASE WHEN BITAND(flags, 1) = 0 THEN 1 ELSE 0 END), 0)
        INTO l_total, l_disabled
        FROM SYS.SQLOBJ$ WHERE obj_type = 2;
      DBMS_OUTPUT.PUT_LINE('After: Baselines: ' || l_total || ', Disabled: ' || l_disabled);
    EXCEPTION WHEN OTHERS THEN
      DBMS_OUTPUT.PUT_LINE('After summary error: ' || SQLERRM);
    END;

    FOR r IN (
      SELECT occupant_name, occupant_desc, ROUND(space_usage_kbytes/1024/1024, 2) AS space_gb
      FROM   v$sysaux_occupants
      WHERE  occupant_name = 'SQL_MANAGEMENT_BASE'
    ) LOOP
      DBMS_OUTPUT.PUT_LINE('After: SYSAUX SMB: ' || TO_CHAR(r.space_gb) || ' GB');
    END LOOP;
  END cleanup;

  PROCEDURE mgmnt(
    p_mode             IN VARCHAR2 DEFAULT 'REPORT',
    p_retention_weeks  IN NUMBER   DEFAULT 26,
    p_space_budget_pct IN NUMBER   DEFAULT 10,
    p_capture_schema   IN VARCHAR2 DEFAULT NULL,
    p_exclude_sql_like IN VARCHAR2 DEFAULT NULL
  )
  IS
    l_changed PLS_INTEGER := 0;
  BEGIN
    DBMS_OUTPUT.PUT_LINE('SYSAUX SPM Management Package');
    DBMS_OUTPUT.PUT_LINE('MODE: '||p_mode);

    -- 1. Report current SMB config
    FOR r IN (
      SELECT parameter_name, parameter_value FROM dba_sql_management_config ORDER BY parameter_name
    ) LOOP
      DBMS_OUTPUT.PUT_LINE(r.parameter_name || ': ' || r.parameter_value);
    END LOOP;

    -- 2. Policy adjustment
    IF UPPER(p_mode) = 'ADJUST' THEN
      DBMS_SPM.CONFIGURE('PLAN_RETENTION_WEEKS',  p_retention_weeks);
      DBMS_SPM.CONFIGURE('SPACE_BUDGET_PERCENT', p_space_budget_pct);
      DBMS_OUTPUT.PUT_LINE('Adjusted PLAN_RETENTION_WEEKS to '||p_retention_weeks||', SPACE_BUDGET_PERCENT to '||p_space_budget_pct);
    END IF;

    -- 3. Capture filters
    IF UPPER(p_mode) = 'FILTERS' THEN
      DBMS_SPM.CONFIGURE('AUTO_CAPTURE_PARSING_SCHEMA_NAME', NULL, TRUE);
      DBMS_SPM.CONFIGURE('AUTO_CAPTURE_SQL_TEXT',           NULL, TRUE);
      IF p_capture_schema IS NOT NULL THEN
        DBMS_SPM.CONFIGURE('AUTO_CAPTURE_PARSING_SCHEMA_NAME', p_capture_schema, TRUE);
      END IF;
      IF p_exclude_sql_like IS NOT NULL THEN
        DBMS_SPM.CONFIGURE('AUTO_CAPTURE_SQL_TEXT', p_exclude_sql_like, FALSE);
      END IF;
      DBMS_OUTPUT.PUT_LINE('Capture filters set.');
    END IF;

    -- 4. AUTOPURGE flip (cursor = row-by-row, no TEMP issue)
    IF UPPER(p_mode) = 'AUTOPURGE' THEN
      FOR r IN (
        SELECT sql_handle, plan_name
        FROM   dba_sql_plan_baselines
        WHERE  autopurge = 'NO'
        AND    fixed    = 'NO'
        AND    accepted = 'NO'
      ) LOOP
        l_changed := l_changed + DBMS_SPM.ALTER_SQL_PLAN_BASELINE(
          sql_handle      => r.sql_handle,
          plan_name       => r.plan_name,
          attribute_name  => 'autopurge',
          attribute_value => 'YES');
      END LOOP;
      DBMS_OUTPUT.PUT_LINE('Total plans changed: ' || l_changed);
    END IF;

    -- 5. Post-action config
    FOR r IN (
      SELECT parameter_name, parameter_value FROM dba_sql_management_config ORDER BY parameter_name
    ) LOOP
      DBMS_OUTPUT.PUT_LINE('Post: ' || r.parameter_name || ': ' || r.parameter_value);
    END LOOP;
  END mgmnt;

  PROCEDURE bulk_cleanup(
    p_mode                  IN VARCHAR2 DEFAULT 'REPORT_ONLY',
    p_target                IN VARCHAR2 DEFAULT 'NOT_ACCEPTED',
    p_created_before_months IN NUMBER   DEFAULT 6,
    p_created_after_months  IN NUMBER   DEFAULT NULL,
    p_batch_size            IN NUMBER   DEFAULT 1000,
    p_max_batch             IN NUMBER   DEFAULT NULL,   -- adaptive upper limit; NULL = fixed batch
    p_max_fra_pct           IN NUMBER   DEFAULT 85,
    p_max_pga_pct           IN NUMBER   DEFAULT 75,
    p_max_hours             IN NUMBER   DEFAULT NULL
  )
  IS
    l_mode        VARCHAR2(30) := UPPER(NVL(p_mode, 'REPORT_ONLY'));
    l_target      VARCHAR2(30) := UPPER(NVL(p_target, 'NOT_ACCEPTED'));
    l_cutoff_date DATE := ADD_MONTHS(SYSDATE, -p_created_before_months);
    l_after_date  DATE := CASE WHEN p_created_after_months IS NOT NULL
                               THEN ADD_MONTHS(SYSDATE, -p_created_after_months)
                               ELSE NULL END;
    l_total_cnt   NUMBER := 0;
    l_dropped     NUMBER := 0;
    l_rc          NUMBER := 0;
    l_batch_cnt   NUMBER := 0;
    l_space_before NUMBER := 0;
    l_space_after  NUMBER := 0;
    l_start_time  DATE := SYSDATE;
    l_fra_pct     NUMBER := 0;
    l_dest1_pct   NUMBER := 0;
    l_archive_gb  NUMBER := 0;
    l_stop_reason VARCHAR2(200) := NULL;
    l_log_id      NUMBER := 0;
    l_batch_seq   NUMBER := 0;
    l_batch_dropped NUMBER := 0;
    l_remaining   NUMBER := 0;
    l_skipped     NUMBER := 0;  -- handles already dropped by another parallel session
    l_pga_pct     NUMBER := 0;

    -- ORA-38131: SQL plan baseline does not exist (dropped by another parallel session)
    e_no_baseline EXCEPTION;
    PRAGMA EXCEPTION_INIT(e_no_baseline, -38131);

    -- Adaptive batch sizing
    -- l_cur_batch grows/shrinks each iteration to keep each batch ~30 seconds.
    -- When p_max_batch IS NULL, l_cur_batch stays fixed at p_batch_size.
    l_cur_batch      NUMBER := NVL(p_batch_size, 1000);  -- current batch size
    l_min_batch      NUMBER := NVL(p_batch_size, 1000);  -- floor
    l_max_batch      NUMBER := NVL(p_max_batch,  NVL(p_batch_size, 1000));  -- ceiling
    l_batch_start    DATE;                               -- start time of this batch
    l_batch_secs     NUMBER;                             -- seconds this batch took
    l_target_secs    CONSTANT NUMBER := 30;              -- ideal seconds per batch
    l_fast_threshold CONSTANT NUMBER := 60;              -- below = go faster
    l_slow_threshold CONSTANT NUMBER := 180;             -- above = slow down
    l_fra_prev       NUMBER := 0;                        -- FRA% from previous batch
    l_fra_delta      NUMBER := 0;                        -- FRA growth this batch

    -- REF CURSOR + BULK COLLECT for efficient fetching
    TYPE t_handle_tab IS TABLE OF VARCHAR2(128);
    l_handles     t_handle_tab;
    l_cur         SYS_REFCURSOR;

  BEGIN
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('==== BULK CLEANUP ====');
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('Mode:           ' || l_mode);
    DBMS_OUTPUT.PUT_LINE('Target:         ' || l_target);
    DBMS_OUTPUT.PUT_LINE('Created Before: ' || TO_CHAR(l_cutoff_date, 'YYYY-MM-DD'));
    IF l_after_date IS NOT NULL THEN
      DBMS_OUTPUT.PUT_LINE('Created After:  ' || TO_CHAR(l_after_date, 'YYYY-MM-DD'));
      DBMS_OUTPUT.PUT_LINE('Window:         ' || TO_CHAR(l_after_date, 'YYYY-MM-DD') || ' to ' || TO_CHAR(l_cutoff_date, 'YYYY-MM-DD'));
    END IF;
    DBMS_OUTPUT.PUT_LINE('Batch Size:     ' || p_batch_size);
    IF p_max_fra_pct > 0 THEN
      DBMS_OUTPUT.PUT_LINE('FRA Threshold:  ' || p_max_fra_pct || '% (will stop if exceeded)');
    END IF;
    IF p_max_pga_pct > 0 THEN
      DBMS_OUTPUT.PUT_LINE('PGA Threshold:  ' || p_max_pga_pct || '% (will stop if exceeded)');
    END IF;
    IF p_max_hours IS NOT NULL THEN
      DBMS_OUTPUT.PUT_LINE('Max Runtime:    ' || p_max_hours || ' hours');
    END IF;
    DBMS_OUTPUT.PUT_LINE('');

    -- Space before
    BEGIN
      SELECT ROUND(space_usage_kbytes/1024/1024, 4) INTO l_space_before
      FROM v$sysaux_occupants WHERE occupant_name = 'SQL_MANAGEMENT_BASE';
      DBMS_OUTPUT.PUT_LINE('SMB Space Before: ' || l_space_before || ' GB');
    EXCEPTION WHEN OTHERS THEN NULL;
    END;

    -- Set session info for V$SESSION monitoring
    DBMS_APPLICATION_INFO.SET_MODULE(
      module_name => 'SYSAUX_BULK_CLEANUP',
      action_name => l_mode || ' ' || l_target
    );

    -- ============================================================
    -- Session-level tuning for bulk operations
    -- ============================================================
    -- These are safe for this session only and restored at the end.
    IF l_mode IN ('DROP_ONLY','DROP_AND_SHRINK') THEN
      -- Force parallel query: ensures optimizer uses parallel on 300GB+ tables
      EXECUTE IMMEDIATE 'ALTER SESSION FORCE PARALLEL QUERY PARALLEL 8';
      -- Direct path reads: bypass buffer cache for large scans (avoids cache pollution)
      BEGIN
        EXECUTE IMMEDIATE 'ALTER SESSION SET "_serial_direct_read" = ALWAYS';
      EXCEPTION WHEN OTHERS THEN NULL;  -- hidden param, ignore if not available
      END;
      -- Recyclebin off: eliminate overhead during mass internal deletes
      EXECUTE IMMEDIATE 'ALTER SESSION SET RECYCLEBIN = OFF';
      -- DDL lock timeout: prevent SHRINK failures on brief lock contention
      EXECUTE IMMEDIATE 'ALTER SESSION SET DDL_LOCK_TIMEOUT = 300';
      DBMS_OUTPUT.PUT_LINE('Session tuning: PARALLEL 8, direct reads, recyclebin OFF, DDL_LOCK_TIMEOUT 300');
    END IF;

    -- Count candidates via SYS base tables (no sql_handle needed for counting;
    -- signature has 1:1 mapping to sql_handle)
    IF l_target = 'NOT_ACCEPTED' THEN
      SELECT /*+ PARALLEL(a,8) */ COUNT(DISTINCT a.signature) INTO l_total_cnt
        FROM sys.sqlobj$auxdata a
        JOIN sys.sqlobj$ o ON o.signature = a.signature AND o.obj_type = a.obj_type AND o.plan_id = a.plan_id
        WHERE a.obj_type = 2
          AND BITAND(o.flags, 2) = 0   -- not accepted
          AND a.created < l_cutoff_date
          AND (l_after_date IS NULL OR a.created >= l_after_date);
    ELSIF l_target = 'NEVER_EXECUTED' THEN
      SELECT /*+ PARALLEL(a,8) */ COUNT(DISTINCT a.signature) INTO l_total_cnt
        FROM sys.sqlobj$auxdata a
        JOIN sys.sqlobj$ o ON o.signature = a.signature AND o.obj_type = a.obj_type AND o.plan_id = a.plan_id
        WHERE a.obj_type = 2
          AND o.last_executed IS NULL
          AND a.created < l_cutoff_date
          AND (l_after_date IS NULL OR a.created >= l_after_date);
    ELSIF l_target = 'ALL_STALE' THEN
      SELECT /*+ PARALLEL(a,8) */ COUNT(DISTINCT a.signature) INTO l_total_cnt
        FROM sys.sqlobj$auxdata a
        JOIN sys.sqlobj$ o ON o.signature = a.signature AND o.obj_type = a.obj_type AND o.plan_id = a.plan_id
        WHERE a.obj_type = 2
          AND (o.last_executed IS NULL OR o.last_executed < l_cutoff_date)
          AND a.created < l_cutoff_date
          AND (l_after_date IS NULL OR a.created >= l_after_date)
          AND BITAND(o.flags, 4) = 0;  -- exclude FIXED baselines (bit 4)
    ELSIF l_target = 'ALL_OLD' THEN
      SELECT /*+ PARALLEL(a,8) */ COUNT(DISTINCT a.signature) INTO l_total_cnt
        FROM sys.sqlobj$auxdata a
        JOIN sys.sqlobj$ o ON o.signature = a.signature AND o.obj_type = a.obj_type AND o.plan_id = a.plan_id
        WHERE a.obj_type = 2
          AND a.created < l_cutoff_date
          AND (l_after_date IS NULL OR a.created >= l_after_date)
          AND BITAND(o.flags, 4) = 0;  -- exclude FIXED baselines (bit 4)
    ELSE
      DBMS_OUTPUT.PUT_LINE('ERROR: Invalid target. Use NOT_ACCEPTED, NEVER_EXECUTED, ALL_STALE, or ALL_OLD.');
      RETURN;
    END IF;

    -- Now set client info with the count
    DBMS_APPLICATION_INFO.SET_CLIENT_INFO(
      'target=' || l_target || ' window=' || TO_CHAR(l_after_date,'YYYY-MM-DD') || '..' || TO_CHAR(l_cutoff_date,'YYYY-MM-DD') || ' candidates~' || l_total_cnt
    );

    -- Insert progress log row (visible to other sessions after COMMIT)
    IF l_mode IN ('DROP_ONLY','DROP_AND_SHRINK') THEN
      BEGIN
        SELECT SYSAUX_SPM_REPORT_LOG_SEQ.NEXTVAL INTO l_log_id FROM DUAL;
        INSERT INTO SYSAUX_SPM_REPORT_LOG (
          REPORT_ID, REPORT_DATE, REPORT_TYPE,
          BASELINES_BEFORE, SPACE_BEFORE_MB,
          BULK_STATUS, BULK_TARGET, BULK_MODE,
          PLANS_DROPPED, HANDLES_PROCESSED, ELAPSED_HOURS, FRA_PCT,
          LAST_UPDATE
        ) VALUES (
          l_log_id, l_start_time, 'BULK_CLEANUP',
          l_total_cnt, l_space_before * 1024,  -- convert GB to MB
          'RUNNING', l_target, l_mode,
          0, 0, 0, l_fra_pct,
          SYSDATE
        );
        COMMIT;
      EXCEPTION WHEN OTHERS THEN
        l_log_id := 0;  -- table may not exist; continue without logging
      END;
    END IF;
    DBMS_OUTPUT.PUT_LINE('Estimated candidates (approx): ' || l_total_cnt);

    IF l_mode = 'REPORT_ONLY' THEN
      DBMS_OUTPUT.PUT_LINE('');
      DBMS_OUTPUT.PUT_LINE('-- REPORT_ONLY: No changes made.');
      DBMS_OUTPUT.PUT_LINE('-- To drop:          p_mode => ''DROP_ONLY''');
      DBMS_OUTPUT.PUT_LINE('-- To drop + shrink: p_mode => ''DROP_AND_SHRINK''');
      DBMS_OUTPUT.PUT_LINE('============================================================');
      RETURN;
    END IF;

    -- Drop loop: open a REF CURSOR based on target, then BULK COLLECT + drop
    DBMS_OUTPUT.PUT_LINE('');
    DBMS_OUTPUT.PUT_LINE('-- Starting bulk drop...');

    -- Use BATCH NOWAIT commits for speed: redo is grouped and process doesn't
    -- wait for log writer.  Safe because drops are idempotent - if the session
    -- crashes, re-run picks up where it left off.
    EXECUTE IMMEDIATE 'ALTER SESSION SET COMMIT_WRITE = ''BATCH,NOWAIT''';

    -- Open the appropriate cursor via SYS base tables (avoids TEMP exhaustion
    -- on large DBs). SYS.SQLOBJ$AUXDATA has created column.
    -- SYS.SQLOBJ$ has flags for accepted/fixed status and last_executed.
    -- sql_handle is derived: 'SQL_' || hex(signature)  (SYS.SQL$ column names
    -- vary across patches, so we avoid joining it entirely).
    -- DISTINCT signature => one DROP call drops all plans for that handle.
    IF l_target = 'NOT_ACCEPTED' THEN
      OPEN l_cur FOR
        SELECT /*+ PARALLEL(a,8) */ DISTINCT
               'SQL_' || LOWER(LPAD(TO_CHAR(a.signature, 'FMXXXXXXXXXXXXXXXX'), 16, '0'))
        FROM   sys.sqlobj$auxdata a
        JOIN   sys.sqlobj$ o ON o.signature = a.signature AND o.obj_type = a.obj_type AND o.plan_id = a.plan_id
        WHERE  a.obj_type = 2
        AND    BITAND(o.flags, 2) = 0      -- not accepted
        AND    a.created < l_cutoff_date
        AND    (l_after_date IS NULL OR a.created >= l_after_date);
    ELSIF l_target = 'NEVER_EXECUTED' THEN
      OPEN l_cur FOR
        SELECT /*+ PARALLEL(a,8) */ DISTINCT
               'SQL_' || LOWER(LPAD(TO_CHAR(a.signature, 'FMXXXXXXXXXXXXXXXX'), 16, '0'))
        FROM   sys.sqlobj$auxdata a
        JOIN   sys.sqlobj$ o ON o.signature = a.signature AND o.obj_type = a.obj_type AND o.plan_id = a.plan_id
        WHERE  a.obj_type = 2
        AND    o.last_executed IS NULL
        AND    a.created < l_cutoff_date
        AND    (l_after_date IS NULL OR a.created >= l_after_date);
    ELSIF l_target = 'ALL_STALE' THEN
      OPEN l_cur FOR
        SELECT /*+ PARALLEL(a,8) */ DISTINCT
               'SQL_' || LOWER(LPAD(TO_CHAR(a.signature, 'FMXXXXXXXXXXXXXXXX'), 16, '0'))
        FROM   sys.sqlobj$auxdata a
        JOIN   sys.sqlobj$ o ON o.signature = a.signature AND o.obj_type = a.obj_type AND o.plan_id = a.plan_id
        WHERE  a.obj_type = 2
        AND    (o.last_executed IS NULL OR o.last_executed < l_cutoff_date)
        AND    a.created < l_cutoff_date
        AND    (l_after_date IS NULL OR a.created >= l_after_date)
        AND    BITAND(o.flags, 4) = 0;     -- exclude FIXED (bit 4)
    ELSIF l_target = 'ALL_OLD' THEN
      OPEN l_cur FOR
        SELECT /*+ PARALLEL(a,8) */ DISTINCT
               'SQL_' || LOWER(LPAD(TO_CHAR(a.signature, 'FMXXXXXXXXXXXXXXXX'), 16, '0'))
        FROM   sys.sqlobj$auxdata a
        JOIN   sys.sqlobj$ o ON o.signature = a.signature AND o.obj_type = a.obj_type AND o.plan_id = a.plan_id
        WHERE  a.obj_type = 2
        AND    a.created < l_cutoff_date
        AND    (l_after_date IS NULL OR a.created >= l_after_date)
        AND    BITAND(o.flags, 4) = 0;     -- exclude FIXED (bit 4)
    END IF;

    -- Single BULK COLLECT loop for all targets
    IF p_max_batch IS NOT NULL THEN
      DBMS_OUTPUT.PUT_LINE('Adaptive batch: min=' || l_min_batch || ', max=' || l_max_batch || ', target=' || l_target_secs || 's/batch');
    END IF;
    LOOP
      l_batch_start := SYSDATE;
      FETCH l_cur BULK COLLECT INTO l_handles LIMIT l_cur_batch;
      EXIT WHEN l_handles.COUNT = 0;

      l_batch_dropped := 0;
      FOR i IN 1..l_handles.COUNT LOOP
        BEGIN
          l_rc := DBMS_SPM.DROP_SQL_PLAN_BASELINE(sql_handle => l_handles(i), plan_name => NULL);
          l_batch_dropped := l_batch_dropped + NVL(l_rc, 0);
        EXCEPTION
          WHEN e_no_baseline THEN
            l_skipped := l_skipped + 1;  -- already dropped by another parallel session
          WHEN OTHERS THEN
            l_skipped := l_skipped + 1;  -- unexpected error - log but keep going
        END;
        l_batch_cnt := l_batch_cnt + 1;
      END LOOP;
      l_batch_secs := (SYSDATE - l_batch_start) * 86400;
      l_dropped := l_dropped + l_batch_dropped;
      COMMIT WRITE BATCH NOWAIT;

      -- ---------------------------------------------------------------
      -- Adaptive batch size adjustment (only when p_max_batch IS set)
      -- Target: keep each batch close to l_target_secs seconds.
      -- Safety: back off immediately if FRA is climbing fast.
      -- ---------------------------------------------------------------
      IF p_max_batch IS NOT NULL THEN
        l_fra_delta := l_fra_pct - l_fra_prev;  -- FRA growth this batch
        l_fra_prev  := l_fra_pct;
        IF l_fra_delta >= 2 THEN
          -- FRA climbing fast: back off to min batch regardless of speed
          l_cur_batch := l_min_batch;
          DBMS_OUTPUT.PUT_LINE('   [ADAPTIVE] FRA rising fast (+' || l_fra_delta || '%) - batch reset to min: ' || l_cur_batch);
        ELSIF l_batch_secs < l_fast_threshold AND l_cur_batch < l_max_batch THEN
          -- Batch was fast: grow (double, capped at max)
          l_cur_batch := LEAST(l_cur_batch * 2, l_max_batch);
          DBMS_OUTPUT.PUT_LINE('   [ADAPTIVE] Batch fast (' || TO_CHAR(ROUND(l_batch_secs)) || 's) - increasing to: ' || l_cur_batch);
        ELSIF l_batch_secs > l_slow_threshold AND l_cur_batch > l_min_batch THEN
          -- Batch was slow: shrink (halve, floored at min)
          l_cur_batch := GREATEST(TRUNC(l_cur_batch / 2), l_min_batch);
          DBMS_OUTPUT.PUT_LINE('   [ADAPTIVE] Batch slow (' || TO_CHAR(ROUND(l_batch_secs)) || 's) - reducing to: ' || l_cur_batch);
        END IF;
      END IF;

      -- Safety checks (once per batch)
      -- 1. FRA usage check
      IF p_max_fra_pct > 0 THEN
        BEGIN
          SELECT ROUND(space_used*100/NULLIF(space_limit,0)) INTO l_fra_pct FROM v$recovery_file_dest WHERE ROWNUM = 1;
        EXCEPTION WHEN OTHERS THEN l_fra_pct := 0; END;
        IF l_fra_pct >= p_max_fra_pct THEN
          l_stop_reason := 'FRA usage at ' || l_fra_pct || '% (threshold: ' || p_max_fra_pct || '%)';
        END IF;
      END IF;
      -- 2. Fallback: Check log_archive_dest_1 if FRA is not used or if dest is blocked
      IF l_stop_reason IS NULL AND p_max_fra_pct > 0 THEN
        DECLARE
          l_dest_status VARCHAR2(30);
          l_dest_error  VARCHAR2(4000);
        BEGIN
          SELECT NVL(ROUND(quota_used * 100 / NULLIF(quota_size, 0)), 0),
                 UPPER(NVL(status, 'VALID')),
                 TRIM(error)
            INTO l_dest1_pct, l_dest_status, l_dest_error
            FROM v$archive_dest
           WHERE dest_id = 1
             AND ROWNUM = 1;

          IF l_dest1_pct >= p_max_fra_pct THEN
            l_stop_reason := 'log_archive_dest_1 at ' || l_dest1_pct || '% full (threshold: ' || p_max_fra_pct || '%)';
          ELSIF l_dest_status != 'VALID' OR l_dest_error IS NOT NULL THEN
            l_stop_reason := 'log_archive_dest_1 STATUS=' || l_dest_status || ' ERROR=[' || NVL(l_dest_error,'None') || ']';
          END IF;
        EXCEPTION WHEN OTHERS THEN NULL; END;
      END IF;
      -- 3. PGA Memory usage check
      IF l_stop_reason IS NULL AND p_max_pga_pct > 0 THEN
        BEGIN
          SELECT ROUND((a.value / NULLIF(TO_NUMBER(l.value),0)) * 100) INTO l_pga_pct
          FROM v$pgastat a, v$parameter l
          WHERE a.name = 'total PGA allocated' AND l.name = 'pga_aggregate_limit';
        EXCEPTION WHEN OTHERS THEN l_pga_pct := 0; END;
        IF l_pga_pct >= p_max_pga_pct THEN
          l_stop_reason := 'PGA memory usage at ' || l_pga_pct || '% (threshold: ' || p_max_pga_pct || '%)';
        END IF;
      END IF;
      -- Archive log generated (informational)
      BEGIN
        SELECT ROUND(NVL(SUM(blocks * block_size), 0) / 1024/1024/1024, 2)
          INTO l_archive_gb
          FROM v$archived_log
         WHERE completion_time >= l_start_time;
      EXCEPTION WHEN OTHERS THEN l_archive_gb := 0; END;
      IF l_stop_reason IS NULL AND p_max_hours IS NOT NULL THEN
        IF (SYSDATE - l_start_time) * 24 >= p_max_hours THEN
          l_stop_reason := 'Max runtime reached (' || p_max_hours || ' hours)';
        END IF;
      END IF;
      DBMS_OUTPUT.PUT_LINE('   Progress: ' || l_dropped || ' plans dropped (' || l_batch_cnt || ' sql_handles)' ||
        CASE WHEN l_fra_pct > 0 THEN ' | FRA: ' || l_fra_pct || '%' ELSE '' END ||
        CASE WHEN l_dest1_pct > 0 THEN ' | Dest1: ' || l_dest1_pct || '%' ELSE '' END ||
        CASE WHEN l_archive_gb > 0 THEN ' | ArchLog: ' || l_archive_gb || 'GB' ELSE '' END);
      DBMS_APPLICATION_INFO.SET_ACTION(
        'DROP ' || l_target || ': ' || l_dropped || ' plans/' || l_batch_cnt || ' hdl, FRA=' || l_fra_pct || '%, D1=' || l_dest1_pct || '%, arch=' || l_archive_gb || 'GB, ' || TO_CHAR(ROUND((SYSDATE - l_start_time)*24*60)) || 'min'
      );
      IF l_log_id > 0 THEN
        l_batch_seq := l_batch_seq + 1;
        -- Quick remaining count from SQLOBJ$ (fast, no TEMP)
        BEGIN
          SELECT COUNT(*) INTO l_remaining FROM SYS.SQLOBJ$ WHERE obj_type = 2;
        EXCEPTION WHEN OTHERS THEN l_remaining := NULL; END;
        BEGIN
          INSERT INTO SYSAUX_SPM_REPORT_LOG (
            REPORT_ID, PARENT_ID, BATCH_SEQ, REPORT_DATE, REPORT_TYPE,
            BULK_STATUS, BULK_TARGET, BULK_MODE,
            PLANS_DROPPED, BATCH_DROPPED, HANDLES_PROCESSED, REMAINING_CNT,
            ELAPSED_HOURS, FRA_PCT, STOP_REASON, LAST_UPDATE
          ) VALUES (
            SYSAUX_SPM_REPORT_LOG_SEQ.NEXTVAL, l_log_id, l_batch_seq, SYSDATE, 'BULK_PROGRESS',
            'RUNNING', l_target, l_mode,
            l_dropped, l_batch_dropped, l_batch_cnt, l_remaining,
            ROUND((SYSDATE - l_start_time)*24, 4), l_fra_pct, l_stop_reason, SYSDATE
          );
          COMMIT;
        EXCEPTION WHEN OTHERS THEN NULL;
        END;
      END IF;
      IF l_stop_reason IS NOT NULL THEN
        DBMS_OUTPUT.PUT_LINE('   ** SAFETY STOP: ' || l_stop_reason);
        DBMS_OUTPUT.PUT_LINE('   ** Re-run the same command to resume (already-dropped baselines are skipped).');
        EXIT;
      END IF;
    END LOOP;
    CLOSE l_cur;
    COMMIT;  -- final sync commit to flush any pending redo
    -- Restore default commit behavior
    BEGIN
      EXECUTE IMMEDIATE 'ALTER SESSION SET COMMIT_WRITE = ''IMMEDIATE,WAIT''';
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
    -- Restore session defaults
    BEGIN
      EXECUTE IMMEDIATE 'ALTER SESSION DISABLE PARALLEL QUERY';
      EXECUTE IMMEDIATE 'ALTER SESSION SET "_serial_direct_read" = AUTO';
      EXECUTE IMMEDIATE 'ALTER SESSION SET RECYCLEBIN = ON';
      EXECUTE IMMEDIATE 'ALTER SESSION SET DDL_LOCK_TIMEOUT = 10';
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
    DBMS_OUTPUT.PUT_LINE('-- Bulk drop ' || CASE WHEN l_stop_reason IS NOT NULL THEN 'paused' ELSE 'complete' END
      || ': ' || l_dropped || ' plans dropped (' || l_batch_cnt || ' sql_handles, '
      || TO_CHAR(ROUND((SYSDATE - l_start_time) * 24, 2)) || ' hours)');

    -- Shrink if requested
    IF l_mode = 'DROP_AND_SHRINK' THEN
      DBMS_OUTPUT.PUT_LINE('');
      DBMS_OUTPUT.PUT_LINE('-- Shrinking SMB tables and LOBs (LOBs first for safety)...');
      
      DECLARE
        TYPE t_lob_rec IS RECORD (tbl VARCHAR2(30), col VARCHAR2(30));
        TYPE t_lob_tab IS TABLE OF t_lob_rec;
        l_lobs t_lob_tab := t_lob_tab();
        l_check_reason VARCHAR2(4000);
        l_fra_chk NUMBER;
        l_dest1_chk NUMBER;
        l_pga_chk NUMBER;
        l_undo_chk NUMBER;
        l_dest_status VARCHAR2(30);
        l_dest_error VARCHAR2(4000);

        -- Local procedure to run safety checks before each shrink operation
        PROCEDURE check_safety IS
        BEGIN
          l_check_reason := NULL;
          -- 1. FRA check
          IF p_max_fra_pct > 0 THEN
            BEGIN
              SELECT ROUND(space_used*100/NULLIF(space_limit,0)) INTO l_fra_chk FROM v$recovery_file_dest WHERE ROWNUM = 1;
            EXCEPTION WHEN OTHERS THEN l_fra_chk := 0; END;
            IF l_fra_chk >= p_max_fra_pct THEN l_check_reason := 'FRA usage at ' || l_fra_chk || '%'; END IF;
          END IF;
          -- 2. Dest1 check
          IF l_check_reason IS NULL AND p_max_fra_pct > 0 THEN
            BEGIN
              SELECT NVL(ROUND(quota_used * 100 / NULLIF(quota_size, 0)), 0), UPPER(NVL(status, 'VALID')), TRIM(error)
                INTO l_dest1_chk, l_dest_status, l_dest_error FROM v$archive_dest WHERE dest_id = 1 AND ROWNUM = 1;
              IF l_dest1_chk >= p_max_fra_pct THEN l_check_reason := 'log_archive_dest_1 at ' || l_dest1_chk || '% full';
              ELSIF l_dest_status != 'VALID' OR l_dest_error IS NOT NULL THEN l_check_reason := 'log_archive_dest_1 STATUS=' || l_dest_status || ' ERROR=[' || NVL(l_dest_error,'None') || ']';
              END IF;
            EXCEPTION WHEN OTHERS THEN NULL; END;
          END IF;
          -- 3. PGA check
          IF l_check_reason IS NULL AND p_max_pga_pct > 0 THEN
            BEGIN
              SELECT ROUND((a.value / NULLIF(TO_NUMBER(l.value),0)) * 100) INTO l_pga_chk
              FROM v$pgastat a, v$parameter l WHERE a.name = 'total PGA allocated' AND l.name = 'pga_aggregate_limit';
            EXCEPTION WHEN OTHERS THEN l_pga_chk := 0; END;
            IF l_pga_chk >= p_max_pga_pct THEN l_check_reason := 'PGA memory usage at ' || l_pga_chk || '%'; END IF;
          END IF;
          -- 4. Undo tablespace check
          IF l_check_reason IS NULL AND p_max_fra_pct > 0 THEN
            BEGIN
              SELECT ROUND(used_percent) INTO l_undo_chk 
              FROM dba_tablespace_usage_metrics 
              WHERE tablespace_name = (SELECT UPPER(value) FROM v$parameter WHERE name='undo_tablespace');
            EXCEPTION WHEN OTHERS THEN l_undo_chk := 0; END;
            IF l_undo_chk >= p_max_fra_pct THEN l_check_reason := 'Undo tablespace at ' || l_undo_chk || '%'; END IF;
          END IF;
          -- 5. Time limit check
          IF l_check_reason IS NULL AND p_max_hours IS NOT NULL THEN
            IF (SYSDATE - l_start_time) * 24 >= p_max_hours THEN l_check_reason := 'Max runtime reached'; END IF;
          END IF;
          -- Raise if failed
          IF l_check_reason IS NOT NULL THEN
            RAISE_APPLICATION_ERROR(-20001, 'JOB PAUSED (SHRINK PHASE): ' || l_check_reason);
          END IF;
        END check_safety;

      BEGIN
        -- 1. Shrink LOB segments first (safer smaller chunks)
        DBMS_APPLICATION_INFO.SET_ACTION('SHRINK: LOB segments');
        DBMS_OUTPUT.PUT_LINE('   Shrinking LOB segments...');
        l_lobs.EXTEND(8);
        l_lobs(1).tbl := 'SQL$';               l_lobs(1).col := 'SPARE2';
        l_lobs(2).tbl := 'SQL$TEXT';            l_lobs(2).col := 'SPARE2';
        l_lobs(3).tbl := 'SQL$TEXT';            l_lobs(3).col := 'SQL_TEXT';
        l_lobs(4).tbl := 'SQLOBJ$';             l_lobs(4).col := 'SPARE2';
        l_lobs(5).tbl := 'SQLOBJ$DATA';         l_lobs(5).col := 'COMP_DATA';
        l_lobs(6).tbl := 'SQLOBJ$DATA';         l_lobs(6).col := 'SPARE2';
        l_lobs(7).tbl := 'SQLOBJ$AUXDATA';      l_lobs(7).col := 'SPARE2';
        l_lobs(8).tbl := 'SQLOBJ$PLAN';         l_lobs(8).col := 'OTHER_XML';
        
        FOR i IN 1..l_lobs.COUNT LOOP
          check_safety; -- Safety check before each LOB
          BEGIN
            DBMS_APPLICATION_INFO.SET_ACTION('SHRINK LOB: ' || l_lobs(i).tbl || '.' || l_lobs(i).col);
            EXECUTE IMMEDIATE 'ALTER TABLE SYS.' || l_lobs(i).tbl || ' MODIFY LOB (' || l_lobs(i).col || ') (SHRINK SPACE CASCADE)';
            DBMS_OUTPUT.PUT_LINE('   LOB shrunk: ' || l_lobs(i).tbl || '.' || l_lobs(i).col);
          EXCEPTION WHEN OTHERS THEN
            DBMS_OUTPUT.PUT_LINE('   -- LOB skip: ' || l_lobs(i).tbl || '.' || l_lobs(i).col || ': ' || SQLERRM);
          END;
        END LOOP;

        -- 2. Shrink base tables (without CASCADE since LOBs are already done)
        DBMS_APPLICATION_INFO.SET_ACTION('SHRINK: starting base tables...');
        DBMS_OUTPUT.PUT_LINE('   Shrinking base tables...');
        FOR t IN (
          SELECT segment_name, ROUND(bytes/1024/1024/1024, 4) AS size_gb
          FROM dba_segments
          WHERE owner = 'SYS'
            AND segment_name IN ('SQL$','SQL$TEXT','SQLOBJ$','SQLOBJ$DATA','SQLOBJ$AUXDATA','SQLOBJ$PLAN')
            AND segment_type = 'TABLE'
          ORDER BY bytes DESC
        ) LOOP
          check_safety; -- Safety check before each Table
          BEGIN
            DBMS_OUTPUT.PUT_LINE('   Shrinking ' || t.segment_name || ' (' || t.size_gb || ' GB)...');
            DBMS_APPLICATION_INFO.SET_ACTION('SHRINK: ' || t.segment_name || ' (' || t.size_gb || ' GB)');
            EXECUTE IMMEDIATE 'ALTER TABLE SYS.' || t.segment_name || ' ENABLE ROW MOVEMENT';
            EXECUTE IMMEDIATE 'ALTER TABLE SYS.' || t.segment_name || ' SHRINK SPACE'; -- No CASCADE
            EXECUTE IMMEDIATE 'ALTER TABLE SYS.' || t.segment_name || ' DISABLE ROW MOVEMENT';
            DBMS_OUTPUT.PUT_LINE('   Done: ' || t.segment_name);
          EXCEPTION WHEN OTHERS THEN
            DBMS_OUTPUT.PUT_LINE('   -- Could not shrink ' || t.segment_name || ': ' || SQLERRM);
          END;
        END LOOP;
        
      END;
      DBMS_OUTPUT.PUT_LINE('-- Shrink complete.');
    END IF;

    -- Space after
    BEGIN
      SELECT ROUND(space_usage_kbytes/1024/1024, 4) INTO l_space_after
      FROM v$sysaux_occupants WHERE occupant_name = 'SQL_MANAGEMENT_BASE';
      DBMS_OUTPUT.PUT_LINE('');
      DBMS_OUTPUT.PUT_LINE('SMB Space After:  ' || l_space_after || ' GB');
      DBMS_OUTPUT.PUT_LINE('Space Reclaimed:  ' || TO_CHAR(ROUND(l_space_before - l_space_after, 4)) || ' GB');
    EXCEPTION WHEN OTHERS THEN NULL;
    END;

    -- Final: update parent row with totals
    IF l_log_id > 0 THEN
      BEGIN
        -- Get final remaining count
        SELECT COUNT(*) INTO l_remaining FROM SYS.SQLOBJ$ WHERE obj_type = 2;
        UPDATE SYSAUX_SPM_REPORT_LOG SET
          BASELINES_AFTER    = l_remaining,
          SPACE_AFTER_MB     = l_space_after * 1024,  -- GB to MB
          SPACE_RECLAIMED_MB = (l_space_before - l_space_after) * 1024,
          PLANS_DROPPED      = l_dropped,
          HANDLES_PROCESSED  = l_batch_cnt,
          REMAINING_CNT      = l_remaining,
          ELAPSED_HOURS      = ROUND((SYSDATE - l_start_time)*24, 4),
          FRA_PCT            = l_fra_pct,
          BULK_STATUS        = CASE WHEN l_stop_reason IS NOT NULL THEN 'STOPPED' ELSE 'COMPLETED' END,
          STOP_REASON        = l_stop_reason,
          LAST_UPDATE        = SYSDATE
        WHERE REPORT_ID = l_log_id;
        COMMIT;
      EXCEPTION WHEN OTHERS THEN NULL;
      END;
    END IF;

    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_APPLICATION_INFO.SET_MODULE(NULL, NULL);
    DBMS_APPLICATION_INFO.SET_CLIENT_INFO(NULL);

    -- Support for "Sleep and Start" orchestration
    -- If we paused due to a safety threshold, raise an error so the scheduler registers it as FAILED.
    -- This prevents it from being marked SUCCEEDED, allowing the Master Job to naturally restart it later.
    IF l_stop_reason IS NOT NULL THEN
      RAISE_APPLICATION_ERROR(-20001, 'JOB PAUSED: ' || l_stop_reason);
    END IF;
  END bulk_cleanup;

END sysaux_spm_mgmt_pkg;
/
