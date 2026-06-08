# P1RDS SYSAUX SPM Cleanup Execution Plan

## Segment Sizes (GB)
- SQLOBJ$PLAN: 313
- SQLOBJ$AUXDATA: 60.91
- SQL$TEXT: 54.95
- SQLOBJ$DATA: 0.07

## Yearly Breakdown (PLAN GB)
- 2025: 0.19
- 2024: 0.25
- 2023: 31.97
- 2022: 104.02
- 2021: 165.78
- 2020: 10.78
- 2012: 0.01

## Cleanup Plan

### 1. Skip recent years (2024, 2025)
- Very small, can be left for a future cycle.

### 2. Combine tiny/old years
- 2020 + 2012: Run as a single job (minimal impact).

### 3. Main cleanup (run each year as a separate job)
- 2023: 31.97 GB PLAN — moderate, good for a first run.
- 2022: 104.02 GB PLAN — large, run in a dedicated window.
- 2021: 165.78 GB PLAN — largest, may want to split by quarter if you see high redo/archive log usage.

## Example Job for 2023
```sql
EXEC sysaux_spm_admin_pkg.bulk_cleanup(
  p_mode => 'DROP_AND_SHRINK',
  p_target => 'ALL_OLD',
  p_created_before_months => 27,  -- Jan 2024
  p_created_after_months  => 39   -- Jan 2023
);
```

## General Guidance
- Always use p_max_fra_pct => 85 and p_max_hours (e.g., 24) for safety.
- Monitor archive log and performance during each run.
- Run shrink after each year or after a group of small years.
- Review log table and space usage after each job before proceeding to the next.

---

*Ready for test deployment. Start with 2023, monitor, then proceed to larger years as safe.*
