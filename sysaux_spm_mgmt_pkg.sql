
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
END sysaux_spm_mgmt_pkg;
/

CREATE OR REPLACE PACKAGE BODY sysaux_spm_mgmt_pkg AS

  PROCEDURE cleanup(
    p_mode                 IN VARCHAR2 DEFAULT 'REPORT_ONLY',
    p_exclude_autopurge_no IN VARCHAR2 DEFAULT 'YES'
  )
  IS
    l_dropped  PLS_INTEGER := 0;
    l_rc       PLS_INTEGER := 0;
    l_report   CLOB;
  BEGIN
    l_report := 'SYSAUX SPM Cleanup/Management Package'||CHR(10)||'MODE: '||p_mode||CHR(10)||'EXCLUDE_AUTOPURGE_NO: '||p_exclude_autopurge_no||CHR(10);

    -- 1. Report SYSAUX space usage
    FOR r IN (
      SELECT occupant_name, occupant_desc, ROUND(space_usage_kbytes/1024/1024, 2) AS space_gb
      FROM   v$sysaux_occupants
      WHERE  occupant_name = 'SQL_MANAGEMENT_BASE'
    ) LOOP
      l_report := l_report || 'SYSAUX SMB: ' || TO_CHAR(r.space_gb) || ' GB' || CHR(10);
    END LOOP;

    -- 2. Report baseline summary
    FOR r IN (
      SELECT NVL(COUNT(*), 0) AS total_baselines,
             NVL(SUM(CASE WHEN last_executed IS NULL THEN 1 ELSE 0 END), 0) AS never_used,
             NVL(SUM(CASE WHEN last_executed < ADD_MONTHS(SYSDATE, -12) THEN 1 ELSE 0 END), 0) AS older_1yr
      FROM   dba_sql_plan_baselines
    ) LOOP
      l_report := l_report || 'Baselines: ' || TO_CHAR(r.total_baselines) || ', Never used: ' || TO_CHAR(r.never_used) || ', Older 1yr: ' || TO_CHAR(r.older_1yr) || CHR(10);
    END LOOP;

    -- 3. Drop candidates if requested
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
        l_report := l_report || 'Dropped ' || l_rc || ' plans for SQL_HANDLE=' || r.sql_handle || CHR(10);
      END LOOP;
      l_report := l_report || 'Total dropped baselines: ' || l_dropped || CHR(10);
    ELSE
      l_report := l_report || 'MODE='||p_mode||' => skipping DROP.'||CHR(10);
    END IF;

    -- 4. Shrink if requested
    IF UPPER(p_mode) = 'DROP_AND_SHRINK' THEN
      l_report := l_report || 'Proceeding with SHRINK of SMB objects...' || CHR(10);
      EXECUTE IMMEDIATE 'ALTER TABLE SYS.SQL$ ENABLE ROW MOVEMENT';
      EXECUTE IMMEDIATE 'ALTER TABLE SYS.SQL$TEXT ENABLE ROW MOVEMENT';
      EXECUTE IMMEDIATE 'ALTER TABLE SYS.SQLOBJ$AUXDATA ENABLE ROW MOVEMENT';
      EXECUTE IMMEDIATE 'ALTER TABLE SYS.SQL$ SHRINK SPACE CASCADE';
      EXECUTE IMMEDIATE 'ALTER TABLE SYS.SQL$TEXT SHRINK SPACE CASCADE';
      EXECUTE IMMEDIATE 'ALTER TABLE SYS.SQLOBJ$AUXDATA SHRINK SPACE CASCADE';
      EXECUTE IMMEDIATE 'ALTER TABLE SYS.SQL$ DISABLE ROW MOVEMENT';
      EXECUTE IMMEDIATE 'ALTER TABLE SYS.SQL$TEXT DISABLE ROW MOVEMENT';
      EXECUTE IMMEDIATE 'ALTER TABLE SYS.SQLOBJ$AUXDATA DISABLE ROW MOVEMENT';
      EXECUTE IMMEDIATE 'ALTER TABLE SYS.SQLOBJ$ SHRINK SPACE CASCADE';
      EXECUTE IMMEDIATE 'ALTER TABLE SYS.SQLOBJ$DATA SHRINK SPACE CASCADE';
      EXECUTE IMMEDIATE 'ALTER TABLE SYS.SQL$ MODIFY LOB (SPARE2) (SHRINK SPACE CASCADE)';
      EXECUTE IMMEDIATE 'ALTER TABLE SYS.SQL$TEXT MODIFY LOB (SPARE2) (SHRINK SPACE CASCADE)';
      EXECUTE IMMEDIATE 'ALTER TABLE SYS.SQL$TEXT MODIFY LOB (SQL_TEXT) (SHRINK SPACE CASCADE)';
      EXECUTE IMMEDIATE 'ALTER TABLE SYS.SQLOBJ$ MODIFY LOB (SPARE2) (SHRINK SPACE CASCADE)';
      EXECUTE IMMEDIATE 'ALTER TABLE SYS.SQLOBJ$DATA MODIFY LOB (COMP_DATA) (SHRINK SPACE CASCADE)';
      EXECUTE IMMEDIATE 'ALTER TABLE SYS.SQLOBJ$DATA MODIFY LOB (SPARE2) (SHRINK SPACE CASCADE)';
      EXECUTE IMMEDIATE 'ALTER TABLE SYS.SQLOBJ$AUXDATA MODIFY LOB (SPARE2) (SHRINK SPACE CASCADE)';
    ELSE
      l_report := l_report || 'MODE='||p_mode||' => skipping SHRINK.'||CHR(10);
    END IF;

    -- 5. After summary
    FOR r IN (
      SELECT NVL(COUNT(*), 0) AS total_baselines,
             NVL(SUM(CASE WHEN last_executed IS NULL THEN 1 ELSE 0 END), 0) AS never_used,
             NVL(SUM(CASE WHEN last_executed < ADD_MONTHS(SYSDATE, -12) THEN 1 ELSE 0 END), 0) AS older_1yr
      FROM   dba_sql_plan_baselines
    ) LOOP
      l_report := l_report || 'After: Baselines: ' || TO_CHAR(r.total_baselines) || ', Never used: ' || TO_CHAR(r.never_used) || ', Older 1yr: ' || TO_CHAR(r.older_1yr) || CHR(10);
    END LOOP;

    FOR r IN (
      SELECT occupant_name, occupant_desc, ROUND(space_usage_kbytes/1024/1024, 2) AS space_gb
      FROM   v$sysaux_occupants
      WHERE  occupant_name = 'SQL_MANAGEMENT_BASE'
    ) LOOP
      l_report := l_report || 'After: SYSAUX SMB: ' || TO_CHAR(r.space_gb) || ' GB' || CHR(10);
    END LOOP;

    -- Write report to a table for later spooling (or use DBMS_OUTPUT)
    DBMS_OUTPUT.PUT_LINE(l_report);
  END cleanup;

  PROCEDURE mgmnt(
    p_mode             IN VARCHAR2 DEFAULT 'REPORT',
    p_retention_weeks  IN NUMBER   DEFAULT 53,
    p_space_budget_pct IN NUMBER   DEFAULT 10,
    p_capture_schema   IN VARCHAR2 DEFAULT NULL,
    p_exclude_sql_like IN VARCHAR2 DEFAULT NULL
  )
  IS
    l_report CLOB;
    l_changed PLS_INTEGER := 0;
  BEGIN
    l_report := 'SYSAUX SPM Management Package'||CHR(10)||'MODE: '||p_mode||CHR(10);

    -- 1. Report current SMB config
    FOR r IN (
      SELECT parameter_name, parameter_value FROM dba_sql_management_config ORDER BY parameter_name
    ) LOOP
      l_report := l_report || r.parameter_name || ': ' || r.parameter_value || CHR(10);
    END LOOP;

    -- 2. Policy adjustment
    IF UPPER(p_mode) = 'ADJUST' THEN
      DBMS_SPM.CONFIGURE('PLAN_RETENTION_WEEKS',  p_retention_weeks);
      DBMS_SPM.CONFIGURE('SPACE_BUDGET_PERCENT', p_space_budget_pct);
      l_report := l_report || 'Adjusted PLAN_RETENTION_WEEKS to '||p_retention_weeks||', SPACE_BUDGET_PERCENT to '||p_space_budget_pct||CHR(10);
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
      l_report := l_report || 'Capture filters set.'||CHR(10);
    END IF;

    -- 4. AUTOPURGE flip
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
      l_report := l_report || 'Total plans changed: ' || l_changed || CHR(10);
    END IF;

    -- 5. Post-action config
    FOR r IN (
      SELECT parameter_name, parameter_value FROM dba_sql_management_config ORDER BY parameter_name
    ) LOOP
      l_report := l_report || 'Post: ' || r.parameter_name || ': ' || r.parameter_value || CHR(10);
    END LOOP;

    DBMS_OUTPUT.PUT_LINE(l_report);
  END mgmnt;

END sysaux_spm_mgmt_pkg;
/
