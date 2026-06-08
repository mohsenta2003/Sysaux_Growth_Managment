
-- =====================================================================
-- Smart Log Table Recreation with History Preservation
-- =====================================================================
-- This script:
-- 1. Backs up existing log table (if it exists)
-- 2. Drops and recreates table with latest structure
-- 3. Restores historical data (v1.0 is backward compatible)
-- 4. Cleans up backup table if restore succeeds
-- =====================================================================

SET SERVEROUTPUT ON

DECLARE
  l_table_exists NUMBER := 0;
  l_backup_count NUMBER := 0;
  l_restore_count NUMBER := 0;
BEGIN
  -- Check if log table exists
  SELECT COUNT(*) INTO l_table_exists
  FROM user_tables
  WHERE table_name = 'SYSAUX_SPM_REPORT_LOG';
  
  IF l_table_exists > 0 THEN
    -- Table exists - backup data
    BEGIN
      EXECUTE IMMEDIATE 'CREATE TABLE SYSAUX_SPM_REPORT_LOG_BACKUP AS SELECT * FROM SYSAUX_SPM_REPORT_LOG';
      EXECUTE IMMEDIATE 'SELECT COUNT(*) FROM SYSAUX_SPM_REPORT_LOG_BACKUP' INTO l_backup_count;
      DBMS_OUTPUT.PUT_LINE('✓ Backed up ' || l_backup_count || ' log records');
    EXCEPTION
      WHEN OTHERS THEN
        IF SQLCODE = -955 THEN
          -- Backup table already exists
          EXECUTE IMMEDIATE 'SELECT COUNT(*) FROM SYSAUX_SPM_REPORT_LOG_BACKUP' INTO l_backup_count;
          DBMS_OUTPUT.PUT_LINE('ℹ Using existing backup table (' || l_backup_count || ' records)');
        ELSE
          DBMS_OUTPUT.PUT_LINE('⚠ Warning: Could not backup logs: ' || SQLERRM);
        END IF;
    END;
  ELSE
    DBMS_OUTPUT.PUT_LINE('ℹ No existing log table - creating fresh');
  END IF;
END;
/

-- Drop table if exists
BEGIN
  EXECUTE IMMEDIATE 'DROP TABLE SYSAUX_SPM_REPORT_LOG CASCADE CONSTRAINTS PURGE';
  DBMS_OUTPUT.PUT_LINE('✓ Dropped existing log table');
EXCEPTION WHEN OTHERS THEN
  IF SQLCODE != -942 THEN RAISE; END IF;
END;
/

-- Drop sequence if exists
BEGIN
  EXECUTE IMMEDIATE 'DROP SEQUENCE SYSAUX_SPM_REPORT_LOG_SEQ';
  DBMS_OUTPUT.PUT_LINE('✓ Dropped existing sequence');
EXCEPTION WHEN OTHERS THEN
  IF SQLCODE != -2289 THEN RAISE; END IF;
END;
/

PROMPT Creating new log table structure...

-- Create new log table with additional columns
CREATE TABLE SYSAUX_SPM_REPORT_LOG (
  REPORT_ID NUMBER PRIMARY KEY,
  PARENT_ID NUMBER,                    -- NULL=parent run row, links batch rows to parent
  BATCH_SEQ NUMBER,                    -- NULL=parent, 1,2,3..=batch progress rows
  REPORT_DATE DATE,
  REPORT_TYPE VARCHAR2(30) DEFAULT 'REPORT',   -- REPORT or BULK_CLEANUP
  BASELINES_BEFORE NUMBER,
  BASELINES_AFTER NUMBER,
  SPACE_BEFORE_MB NUMBER,
  SPACE_AFTER_MB NUMBER,
  SPACE_RECLAIMED_MB NUMBER,
  POSSIBLE_DROP_COUNT NUMBER,
  POSSIBLE_RECLAIM_MB NUMBER,
  AWR_OBJ_COUNT NUMBER,
  AWR_SPACE_BEFORE_MB NUMBER,
  AWR_SPACE_AFTER_MB NUMBER,
  AWR_PURGED_COUNT NUMBER,
  AWR_ERROR_MSG VARCHAR2(4000),
  DETAIL_LEVEL VARCHAR2(20),
  ERROR_MSG VARCHAR2(4000),
  -- Bulk cleanup tracking columns
  BULK_STATUS VARCHAR2(20),          -- RUNNING, COMPLETED, STOPPED
  BULK_TARGET VARCHAR2(30),          -- NOT_ACCEPTED, NEVER_EXECUTED, ALL_STALE, ALL_OLD
  BULK_MODE VARCHAR2(30),            -- REPORT_ONLY, DROP_ONLY, DROP_AND_SHRINK
  PLANS_DROPPED NUMBER,              -- cumulative plans dropped
  BATCH_DROPPED NUMBER,              -- plans dropped in THIS batch only
  HANDLES_PROCESSED NUMBER,          -- cumulative sql_handles processed
  REMAINING_CNT NUMBER,              -- baselines remaining after this batch
  ELAPSED_HOURS NUMBER,              -- hours elapsed since run start
  FRA_PCT NUMBER,                    -- FRA usage % at this point
  STOP_REASON VARCHAR2(200),         -- why it stopped (NULL = normal completion)
  LAST_UPDATE DATE                   -- timestamp of this log entry
);

-- Create new sequence for log table
CREATE SEQUENCE SYSAUX_SPM_REPORT_LOG_SEQ START WITH 1 INCREMENT BY 1;

PROMPT ✓ Log table and sequence created successfully

-- =====================================================================
-- Restore Historical Data (if backup exists)
-- =====================================================================
DECLARE
  l_backup_exists NUMBER := 0;
  l_restored_count NUMBER := 0;
  l_cols VARCHAR2(4000);
BEGIN
  -- Check if backup table exists
  SELECT COUNT(*) INTO l_backup_exists
  FROM user_tables
  WHERE table_name = 'SYSAUX_SPM_REPORT_LOG_BACKUP';
  
  IF l_backup_exists > 0 THEN
    -- Restore data from backup with explicit column mapping for safety
    BEGIN
      -- Build comma-separated list of columns that existed in the backup
      SELECT LISTAGG(column_name, ',') WITHIN GROUP (ORDER BY column_id)
      INTO l_cols
      FROM user_tab_columns
      WHERE table_name = 'SYSAUX_SPM_REPORT_LOG_BACKUP';
      
      -- Dynamically insert only matching columns
      EXECUTE IMMEDIATE 'INSERT INTO SYSAUX_SPM_REPORT_LOG (' || l_cols || ') SELECT ' || l_cols || ' FROM SYSAUX_SPM_REPORT_LOG_BACKUP';
      l_restored_count := SQL%ROWCOUNT;
      COMMIT;
      DBMS_OUTPUT.PUT_LINE('✓ Restored ' || l_restored_count || ' historical log records (Column Mapping Success)');
      
      -- Clean up backup table after successful restore
      EXECUTE IMMEDIATE 'DROP TABLE SYSAUX_SPM_REPORT_LOG_BACKUP PURGE';
      DBMS_OUTPUT.PUT_LINE('✓ Cleaned up backup table');
      
    EXCEPTION
      WHEN OTHERS THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('⚠ Could not restore logs: ' || SQLERRM);
        DBMS_OUTPUT.PUT_LINE('ℹ Backup table SYSAUX_SPM_REPORT_LOG_BACKUP preserved for manual recovery');
    END;
  ELSE
    DBMS_OUTPUT.PUT_LINE('ℹ No backup to restore - starting with empty log table');
  END IF;
END;
/

PROMPT
PROMPT =====================================================================
PROMPT Log table setup complete!
PROMPT =====================================================================
