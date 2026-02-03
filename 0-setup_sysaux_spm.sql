-- SYSAUX SPM Admin Package Setup Script
-- 1. Create log table and sequence
@create_sysaux_spm_report_log.sql

-- 2. Create/replace management package (core logic)
@sysaux_spm_mgmt_pkg.sql

-- 3. Create/replace admin package (user interface)
@sysaux_spm_admin_pkg.sql

-- 4. (Optional) Show errors for both packages
SHOW ERRORS PACKAGE BODY sysaux_spm_mgmt_pkg;
SHOW ERRORS PACKAGE BODY sysaux_spm_admin_pkg;

-- 5. (Optional) Test basic report
-- SET SERVEROUTPUT ON
-- EXEC sysaux_spm_admin_pkg.report_all;
