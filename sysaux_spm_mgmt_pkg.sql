
CREATE OR REPLACE PACKAGE sysaux_spm_mgmt_pkg AS
  -- Modes: 'REPORT_ONLY', 'DROP_ONLY', 'DROP_AND_SHRINK'
  PROCEDURE cleanup(
    p_mode                 IN VARCHAR2 DEFAULT 'REPORT_ONLY',
    p_exclude_autopurge_no IN VARCHAR2 DEFAULT 'YES'
  );

  -- Management: policy/thresholds, filters, autopurge
  PROCEDURE mgmnt(
    p_mode             IN VARCHAR2 DEFAULT 'REPORT',
    p_retention_weeks  IN NUMBER   DEFAULT 53,
    p_space_budget_pct IN NUMBER   DEFAULT 10,
    p_capture_schema   IN VARCHAR2 DEFAULT NULL,
    p_exclude_sql_like IN VARCHAR2 DEFAULT NULL
  );

  -- Bulk cleanup for very large SMB (500GB+)
  -- p_mode: 'REPORT_ONLY' (default), 'DROP_ONLY', 'DROP_AND_SHRINK'
  -- p_target: 'NOT_ACCEPTED' (safe), 'NEVER_EXECUTED', 'ALL_STALE'
  -- p_created_before_months: drop baselines created before N months ago (default 6)
  -- p_batch_size: how many sql_handles to drop per commit (default 500)
  PROCEDURE bulk_cleanup(
    p_mode                  IN VARCHAR2 DEFAULT 'REPORT_ONLY',
    p_target                IN VARCHAR2 DEFAULT 'NOT_ACCEPTED',
    p_created_before_months IN NUMBER   DEFAULT 6,
    p_batch_size            IN NUMBER   DEFAULT 500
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
    p_retention_weeks  IN NUMBER   DEFAULT 53,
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
    p_batch_size            IN NUMBER   DEFAULT 500
  )
  IS
    l_mode        VARCHAR2(30) := UPPER(NVL(p_mode, 'REPORT_ONLY'));
    l_target      VARCHAR2(30) := UPPER(NVL(p_target, 'NOT_ACCEPTED'));
    l_cutoff_date DATE := ADD_MONTHS(SYSDATE, -p_created_before_months);
    l_total_cnt   NUMBER := 0;
    l_dropped     NUMBER := 0;
    l_rc          NUMBER := 0;
    l_batch_cnt   NUMBER := 0;
    l_space_before NUMBER := 0;
    l_space_after  NUMBER := 0;

    CURSOR c_not_accepted IS
      SELECT DISTINCT sql_handle
      FROM   dba_sql_plan_baselines
      WHERE  accepted = 'NO'
      AND    created < l_cutoff_date;

    CURSOR c_never_executed IS
      SELECT DISTINCT sql_handle
      FROM   dba_sql_plan_baselines
      WHERE  last_executed IS NULL
      AND    created < l_cutoff_date
      AND    fixed = 'NO';

    CURSOR c_all_stale IS
      SELECT DISTINCT sql_handle
      FROM   dba_sql_plan_baselines
      WHERE  created < l_cutoff_date
      AND    fixed = 'NO'
      AND    (last_executed IS NULL OR last_executed < l_cutoff_date);

  BEGIN
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('==== BULK CLEANUP ====');
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('Mode:           ' || l_mode);
    DBMS_OUTPUT.PUT_LINE('Target:         ' || l_target);
    DBMS_OUTPUT.PUT_LINE('Cutoff Date:    ' || TO_CHAR(l_cutoff_date, 'YYYY-MM-DD'));
    DBMS_OUTPUT.PUT_LINE('Batch Size:     ' || p_batch_size);
    DBMS_OUTPUT.PUT_LINE('');

    -- Space before
    BEGIN
      SELECT ROUND(space_usage_kbytes/1024/1024, 4) INTO l_space_before
      FROM v$sysaux_occupants WHERE occupant_name = 'SQL_MANAGEMENT_BASE';
      DBMS_OUTPUT.PUT_LINE('SMB Space Before: ' || l_space_before || ' GB');
    EXCEPTION WHEN OTHERS THEN NULL;
    END;

    -- Count candidates using SQLOBJ$ (no TEMP issue)
    IF l_target = 'NOT_ACCEPTED' THEN
      SELECT COUNT(*) INTO l_total_cnt FROM SYS.SQLOBJ$ WHERE obj_type = 2 AND BITAND(flags, 2) = 0;
    ELSIF l_target = 'NEVER_EXECUTED' THEN
      SELECT COUNT(*) INTO l_total_cnt FROM SYS.SQLOBJ$ WHERE obj_type = 2 AND BITAND(flags, 4) = 0;
    ELSIF l_target = 'ALL_STALE' THEN
      SELECT COUNT(*) INTO l_total_cnt FROM SYS.SQLOBJ$ WHERE obj_type = 2 AND BITAND(flags, 4) = 0;
    ELSE
      DBMS_OUTPUT.PUT_LINE('ERROR: Invalid target. Use NOT_ACCEPTED, NEVER_EXECUTED, or ALL_STALE.');
      RETURN;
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

    -- Drop loop
    DBMS_OUTPUT.PUT_LINE('');
    DBMS_OUTPUT.PUT_LINE('-- Starting bulk drop...');

    IF l_target = 'NOT_ACCEPTED' THEN
      FOR r IN c_not_accepted LOOP
        l_rc := DBMS_SPM.DROP_SQL_PLAN_BASELINE(sql_handle => r.sql_handle, plan_name => NULL);
        l_dropped := l_dropped + NVL(l_rc, 0);
        l_batch_cnt := l_batch_cnt + 1;
        IF MOD(l_batch_cnt, p_batch_size) = 0 THEN
          COMMIT;
          DBMS_OUTPUT.PUT_LINE('   Progress: ' || l_dropped || ' plans dropped (' || l_batch_cnt || ' sql_handles processed)');
        END IF;
      END LOOP;
    ELSIF l_target = 'NEVER_EXECUTED' THEN
      FOR r IN c_never_executed LOOP
        l_rc := DBMS_SPM.DROP_SQL_PLAN_BASELINE(sql_handle => r.sql_handle, plan_name => NULL);
        l_dropped := l_dropped + NVL(l_rc, 0);
        l_batch_cnt := l_batch_cnt + 1;
        IF MOD(l_batch_cnt, p_batch_size) = 0 THEN
          COMMIT;
          DBMS_OUTPUT.PUT_LINE('   Progress: ' || l_dropped || ' plans dropped (' || l_batch_cnt || ' sql_handles processed)');
        END IF;
      END LOOP;
    ELSIF l_target = 'ALL_STALE' THEN
      FOR r IN c_all_stale LOOP
        l_rc := DBMS_SPM.DROP_SQL_PLAN_BASELINE(sql_handle => r.sql_handle, plan_name => NULL);
        l_dropped := l_dropped + NVL(l_rc, 0);
        l_batch_cnt := l_batch_cnt + 1;
        IF MOD(l_batch_cnt, p_batch_size) = 0 THEN
          COMMIT;
          DBMS_OUTPUT.PUT_LINE('   Progress: ' || l_dropped || ' plans dropped (' || l_batch_cnt || ' sql_handles processed)');
        END IF;
      END LOOP;
    END IF;
    COMMIT;
    DBMS_OUTPUT.PUT_LINE('-- Bulk drop complete: ' || l_dropped || ' plans dropped (' || l_batch_cnt || ' sql_handles)');

    -- Shrink if requested
    IF l_mode = 'DROP_AND_SHRINK' THEN
      DBMS_OUTPUT.PUT_LINE('');
      DBMS_OUTPUT.PUT_LINE('-- Shrinking SMB tables (largest first)...');
      -- Shrink tables independently, ordered by size
      FOR t IN (
        SELECT segment_name, ROUND(bytes/1024/1024/1024, 4) AS size_gb
        FROM dba_segments
        WHERE owner = 'SYS'
          AND segment_name IN ('SQL$','SQL$TEXT','SQLOBJ$','SQLOBJ$DATA','SQLOBJ$AUXDATA')
          AND segment_type = 'TABLE'
        ORDER BY bytes DESC
      ) LOOP
        BEGIN
          DBMS_OUTPUT.PUT_LINE('   Shrinking ' || t.segment_name || ' (' || t.size_gb || ' GB)...');
          EXECUTE IMMEDIATE 'ALTER TABLE SYS.' || t.segment_name || ' ENABLE ROW MOVEMENT';
          EXECUTE IMMEDIATE 'ALTER TABLE SYS.' || t.segment_name || ' SHRINK SPACE CASCADE';
          EXECUTE IMMEDIATE 'ALTER TABLE SYS.' || t.segment_name || ' DISABLE ROW MOVEMENT';
          DBMS_OUTPUT.PUT_LINE('   Done: ' || t.segment_name);
        EXCEPTION WHEN OTHERS THEN
          DBMS_OUTPUT.PUT_LINE('   -- Could not shrink ' || t.segment_name || ': ' || SQLERRM);
        END;
      END LOOP;
      -- Shrink LOB segments independently
      DBMS_OUTPUT.PUT_LINE('   Shrinking LOB segments...');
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
      DBMS_OUTPUT.PUT_LINE('-- Shrink complete.');
    END IF;

    -- Space after
    BEGIN
      SELECT ROUND(space_usage_kbytes/1024/1024, 4) INTO l_space_after
      FROM v$sysaux_occupants WHERE occupant_name = 'SQL_MANAGEMENT_BASE';
      DBMS_OUTPUT.PUT_LINE('');
      DBMS_OUTPUT.PUT_LINE('SMB Space After:  ' || l_space_after || ' GB');
      DBMS_OUTPUT.PUT_LINE('Space Reclaimed:  ' || ROUND(l_space_before - l_space_after, 4) || ' GB');
    EXCEPTION WHEN OTHERS THEN NULL;
    END;

    DBMS_OUTPUT.PUT_LINE('============================================================');
  END bulk_cleanup;

END sysaux_spm_mgmt_pkg;
/
