# P1RDS SYSAUX SPM Cleanup — Action List

## 1. Preparation
- Ensure valid backup and approved change ticket (e.g., CHG0879979)
- Confirm maintenance window and notify stakeholders
- Connect as SYS/SYSDBA
- If not already installed, run: `@0-setup_sysaux_spm.sql`
- Set `SERVEROUTPUT ON SIZE UNLIMITED` in SQL*Plus

## 2. Assessment (Read-Only)
- Run full inventory report: `EXEC sysaux_spm_admin_pkg.report_all;`
- Review SPM and AWR policies:
  - `EXEC sysaux_spm_admin_pkg.mgmt;`
  - `EXEC sysaux_spm_admin_pkg.set_awr_policy;`
  - `EXEC sysaux_spm_admin_pkg.handle_awr_data;`

## 3. Cleanup Execution (Year-by-Year)
- Skip 2024, 2025 (very small, can be cleaned up later)
- Combine 2020 + 2012 in one job:
  - `EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_AND_SHRINK', p_target => 'ALL_OLD', p_created_before_months => 75, p_created_after_months => 165);`
- For each year (2023, 2022, 2021), run:
  - 2023: `EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_AND_SHRINK', p_target => 'ALL_OLD', p_created_before_months => 27, p_created_after_months => 39);`
  - 2022: `EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_AND_SHRINK', p_target => 'ALL_OLD', p_created_before_months => 39, p_created_after_months => 51);`
  - 2021: `EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_AND_SHRINK', p_target => 'ALL_OLD', p_created_before_months => 51, p_created_after_months => 63);`

## 4. Monitoring and Safety
- Always use `p_max_fra_pct => 85` and `p_max_hours => 24` for all jobs
- Monitor archive log usage and performance during each run
- Review log table and space usage after each job before proceeding

## 5. Post-Cleanup
- Run final report: `EXEC sysaux_spm_admin_pkg.report_all;`
- Communicate results to stakeholders

---
*Update this file with notes after each run (success, issues, space reclaimed, etc.).*
