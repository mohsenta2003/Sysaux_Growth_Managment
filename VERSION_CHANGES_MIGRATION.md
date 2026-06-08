# SYSAUX SPM Toolkit - Version Changes & Migration Guide

## 🔍 Understanding Your Current Setup

**Your Directory:** `v1.0`  
**Actual Code Version:** **v1.0** (Smart PGA Orchestration)  
**Status:** ✅ **Already up-to-date** - no migration needed

The folder name `v1.0` is misleading - your code already contains all v1.0 features as documented in `v1.0_Release_Notes.txt`.

---

## 📈 Version Evolution Summary

### Version 1.4 → 1.5
- Added per-table error handling in shrink operations
- Improved size reporting for shrink operations
- Largest-first ordering for table shrink
- Individual LOB shrink (7 LOB columns)

### Version 1.5 → 1.6
- Introduced `bulk_cleanup` procedure for large databases (500GB+)
- Added FRA (Fast Recovery Area) monitoring
- Implemented batch processing with configurable LIMIT
- Added `PARALLEL(8)` hints for base table queries
- Three-tier drop targets: NOT_ACCEPTED → NEVER_EXECUTED → ALL_STALE
- COMMIT WRITE BATCH NOWAIT optimization

### Version 1.6 → 1.8 ⭐ (Current - Major Update)

#### 1. Smart PGA Threshold Protection
**Problem Solved:** ORA-04036 (PGA out of memory) crashes during parallel cleanup

**New Features:**
```sql
-- In sysaux_spm_mgmt_pkg.bulk_cleanup:
p_max_pga_pct IN NUMBER DEFAULT 75  -- New parameter

-- Behavior:
-- If PGA > 75%: Job pauses gracefully with ORA-20001
-- If PGA > 90%: Emergency brake (master kills youngest job)
-- When PGA < 75%: Jobs resume automatically
```

**Code Location:**
- `sysaux_spm_mgmt_pkg.sql` - Core PGA checking in `bulk_cleanup` procedure
- `p1rds_cleanup_jobs.sql` - Line 409: `p_max_pga_pct => 75`
- `pafpadm_cleanup_jobs.sql` - DEFINE PGA_PCT = 75

---

#### 2. "Sleep and Start" Pipeline (Master Orchestrator)
**Problem Solved:** Manual intervention required when FRA or storage filled up

**New Features:**
- Master job no longer aborts on resource constraints
- Acts as "Traffic Light" - Red (pause) → Green (resume)
- Auto-resumes when:
  - PGA drops below threshold
  - FRA space clears (backup completes)
  - Archive destination space freed
- Wall-clock aware: Hard stop at configurable CUTOFF_HOUR

**Code Location:**
- `p1rds_master_job.sql` - New file (v3 Smart PGA)
- `pafpadm_master_job.sql` - New file (v3 Smart PGA)

**Master Job Key Functions:**
```sql
-- Monitors every 30 seconds:
- time_ok()      -- Check if before cutoff hour
- storage_ok()   -- Check FRA and log_archive_dest_1
- get_pga_pct()  -- Check PGA usage
- already_done() -- Skip completed jobs
- is_running()   -- Count concurrent jobs

-- Auto-scaling:
- Max 3 jobs concurrent (configurable l_max_jobs)
- Launch only if PGA < 75% (l_pga_safe_pct)
- Kill youngest if PGA > 90% (l_pga_panic_pct)
```

---

#### 3. Traditional Storage Support
**Problem Solved:** Non-FRA environments (traditional log_archive_dest_1) needed monitoring

**New Features:**
```sql
-- storage_ok() function now checks BOTH:
1. FRA (v$recovery_file_dest) - if configured
2. Archive Dest 1 (v$archive_dest) - status and error messages

-- Stops if:
- FRA >= 85% (configurable l_fra_limit)
- dest1 status != 'VALID'
- dest1 has error messages
```

**Code Location:**
- Both master job files: `storage_ok()` function

---

#### 4. PAFPADM Synchronization
**Problem Solved:** PAFPADM was behind P1RDS in features

**New Features:**
- PAFPADM now has identical architecture to P1RDS
- Own master orchestrator (`pafpadm_master_job.sql`)
- Full PGA/FRA/storage protection
- 11 cleanup jobs with proper sequencing

**Code Location:**
- `pafpadm/pafpadm_master_job.sql` - New file
- `pafpadm/pafpadm_cleanup_jobs.sql` - Updated with PGA parameter

---

## 🔄 Migration Guide: Moving Customizations to v1.0

### If You Have Custom Changes in Older Versions

#### Step 1: Identify Your Customizations
```bash
# Compare your modified files with baseline v1.0
diff your_old_version/sysaux_spm_admin_pkg.sql v1.0/sysaux_spm_admin_pkg.sql
diff your_old_version/sysaux_spm_mgmt_pkg.sql v1.0/sysaux_spm_mgmt_pkg.sql
```

#### Step 2: Common Customization Points

##### A. Batch Size Tuning
```sql
-- OLD (v1.0 and earlier):
p_batch_size => 1000  -- Fixed batch size

-- NEW (v1.0):
p_batch_size => 10000,     -- Starting/minimum batch
p_max_batch  => 500000     -- Maximum for adaptive sizing
```

**Migration:** Update your job files to use new adaptive batching:
```sql
-- In p1rds_cleanup_jobs.sql or pafpadm_cleanup_jobs.sql:
p_batch_size  => 10000,   -- Your custom starting size
p_max_batch   => 500000,  -- Your custom maximum
```

---

##### B. FRA Threshold Customization
```sql
-- OLD (v1.0):
p_max_fra_pct => 85  -- In bulk_cleanup calls

-- NEW (v1.0 - also in master job):
-- Two places:
-- 1. Individual jobs: p_max_fra_pct => 85
-- 2. Master job: l_fra_limit CONSTANT NUMBER := 85;
```

**Migration:** Update both locations:
```sql
-- In cleanup job files (p1rds_cleanup_jobs.sql):
p_max_fra_pct => 80,  -- Your custom threshold

-- In master job files (p1rds_master_job.sql):
l_fra_limit CONSTANT NUMBER := 80;  -- Must match!
```

---

##### C. Time Window Customization
```sql
-- OLD (v1.0):
p_max_hours => 8  -- Per-job time limit

-- NEW (v1.0):
-- Two mechanisms:
-- 1. Per-job: p_max_hours => 8
-- 2. Master cutoff: CUTOFF_HOUR = 6 (wall-clock time)
```

**Migration:** Choose your approach:
```sql
-- Option 1: Keep per-job limits + master cutoff
-- In cleanup jobs:
p_max_hours => 6,

-- In master job:
DEFINE CUTOFF_HOUR = 12  -- Stop at noon

-- Option 2: Use only master cutoff (recommended)
-- In cleanup jobs:
p_max_hours => NULL,  -- Unlimited per job

-- In master job:
DEFINE CUTOFF_HOUR = 6  -- Master controls all timing
```

---

##### D. PGA Threshold Customization (NEW in v1.0)
```sql
-- If you want more/less conservative PGA limits:

-- In cleanup job files:
p_max_pga_pct => 70,  -- More conservative (default 75)
-- or
p_max_pga_pct => 85,  -- Less conservative

-- In master job files:
l_pga_safe_pct   CONSTANT NUMBER := 70;  -- Must match job setting
l_pga_panic_pct  CONSTANT NUMBER := 85;  -- Emergency kill threshold
```

---

##### E. Concurrency Customization (NEW in v1.0)
```sql
-- In master job files (p1rds_master_job.sql, pafpadm_master_job.sql):

-- OLD: No concurrency control (ran one at a time)
-- NEW: Smart parallel execution

l_max_jobs CONSTANT NUMBER := 3;  -- Default: max 3 parallel jobs

-- Customize:
l_max_jobs CONSTANT NUMBER := 5;  -- More aggressive (watch PGA!)
-- or
l_max_jobs CONSTANT NUMBER := 2;  -- More conservative
```

---

##### F. Custom Retention Periods
```sql
-- OLD and NEW - same parameter:
p_created_before_months => 6,  -- Drop baselines older than 6 months

-- If you customized this, just update the value in job files:
p_created_before_months => 12,  -- Your custom: 12 months
```

---

##### G. Custom Date Ranges (Job Splits)
```sql
-- If you modified the year/quarter splits in cleanup jobs:

-- Example from p1rds_cleanup_jobs.sql:
p_created_before_months => 36,  -- Jan 2023 or earlier (from May 2026)
p_created_after_months  => 47,  -- Feb 2022 or newer

-- Migration: Recalculate dates based on current date
-- Formula: months_ago = MONTHS_BETWEEN(SYSDATE, target_date)
```

---

### Step 3: Package-Level Customizations

#### If You Modified Core Packages (sysaux_spm_admin_pkg.sql, sysaux_spm_mgmt_pkg.sql):

1. **Back up your customized packages:**
   ```bash
   cp your_old_version/sysaux_spm_admin_pkg.sql your_old_version/sysaux_spm_admin_pkg.sql.backup
   cp your_old_version/sysaux_spm_mgmt_pkg.sql your_old_version/sysaux_spm_mgmt_pkg.sql.backup
   ```

2. **Extract your custom logic:**
   - Identify what you changed (use diff/compare tools)
   - Document the business reason for each change

3. **Apply to v1.0 packages:**
   - Open v1.0 versions (which are actually v1.0)
   - Find equivalent sections
   - Carefully merge your custom logic

4. **Key v1.0 additions to preserve:**
   ```sql
   -- In bulk_cleanup procedure:
   - PGA checking: get_pga_pct() function
   - PGA pause: IF l_pga_pct > p_max_pga_pct THEN raise ORA-20001
   - Adaptive batching logic
   - Contention detection
   ```

---

## 📋 Migration Checklist

### Pre-Migration (If You Have Customizations)

- [ ] Document all customizations in old version
- [ ] Export current baseline counts and space usage
- [ ] Back up all custom scripts
- [ ] Test v1.0 in non-production first (if possible)

### Migration Steps

- [ ] Copy v1.0 directory to deployment location
- [ ] Apply customizations from checklist above
- [ ] Update DEFINE variables at top of scripts:
  - [ ] CUTOFF_HOUR
  - [ ] PGA_PCT (PAFPADM only)
  - [ ] Date ranges (if customized)
- [ ] Deploy packages to database:
  - [ ] `0-setup_sysaux_spm.sql` (updates packages)
- [ ] Register jobs:
  - [ ] `p1rds_cleanup_jobs.sql`
  - [ ] `p1rds_master_job.sql`
  - [ ] `pafpadm_cleanup_jobs.sql`
  - [ ] `pafpadm_master_job.sql`
- [ ] Verify job registration:
  ```sql
  SELECT job_name, enabled, comments
  FROM dba_scheduler_jobs
  WHERE job_name LIKE 'P1RDS%' OR job_name LIKE 'PAFPADM%'
  ORDER BY job_name;
  ```

### Post-Migration Testing

- [ ] Run health check:
  ```sql
  EXEC sysaux_spm_admin_pkg.report_all;
  ```
- [ ] Test PGA monitoring (if you can safely spike PGA):
  ```sql
  -- Watch for ORA-20001 pause behavior
  ```
- [ ] Verify monitoring scripts work:
  ```sql
  @p1rds/p1rds_monitor.sql
  @pafpadm/pafpadm_monitor.sql
  ```

---

## 🆕 New Files in v1.0

| File | Status | Description |
|------|--------|-------------|
| `p1rds_master_job.sql` | **NEW** | P1RDS orchestrator with Smart PGA |
| `pafpadm_master_job.sql` | **NEW** | PAFPADM orchestrator with Smart PGA |
| `v1.0_Release_Notes.txt` | **NEW** | Summary of v1.0 changes |
| `WEEKEND_EXECUTION_PLAN.md` | **NEW** | Step-by-step weekend guide |
| `VERSION_CHANGES_MIGRATION.md` | **NEW** | This document |

| File | Status | Changes in v1.0 |
|------|--------|-----------------|
| `sysaux_spm_mgmt_pkg.sql` | **UPDATED** | Added `p_max_pga_pct` parameter to `bulk_cleanup` |
| `p1rds_cleanup_jobs.sql` | **UPDATED** | Added `p_max_pga_pct => 75` to all job calls |
| `pafpadm_cleanup_jobs.sql` | **UPDATED** | Added `DEFINE PGA_PCT = 75` and parameter |
| `p1rds_monitor.sql` | **UPDATED** | Enhanced progress reporting |
| `pafpadm_monitor.sql` | **UPDATED** | Enhanced progress reporting |

---

## 🎯 What Changed in Package Logic

### sysaux_spm_mgmt_pkg.bulk_cleanup Procedure

```sql
-- NEW in v1.0:

-- 1. Added PGA parameter
PROCEDURE bulk_cleanup(
  ...
  p_max_pga_pct IN NUMBER DEFAULT 75,  -- <-- NEW
  ...
);

-- 2. Added PGA checking function
FUNCTION get_pga_pct RETURN NUMBER IS
  l_pga_used     NUMBER;
  l_pga_target   NUMBER;
BEGIN
  SELECT value INTO l_pga_used
  FROM v$pgastat WHERE name = 'total PGA allocated';
  
  SELECT value INTO l_pga_target
  FROM v$pgastat WHERE name = 'aggregate PGA target parameter';
  
  RETURN ROUND(100 * l_pga_used / NULLIF(l_pga_target, 0), 1);
END;

-- 3. Added PGA check in main loop
l_pga_pct := get_pga_pct();
IF l_pga_pct > p_max_pga_pct THEN
  log_message('PGA ' || l_pga_pct || '% exceeds limit ' || p_max_pga_pct || '%. Pausing.');
  RAISE_APPLICATION_ERROR(-20001, 
    'INTENTIONAL_STOP|PGA_LIMIT|PGA=' || l_pga_pct || '%');
END IF;

-- 4. Enhanced storage checking
-- Now checks BOTH FRA and log_archive_dest_1
```

---

## ❓ FAQ

### Q: Why is my folder named "v1.0" but you say it's v1.0?
**A:** The folder name wasn't updated when the v1.0 code was deployed. Check the file headers and `v1.0_Release_Notes.txt` - your code has all v1.0 features.

### Q: Do I need to update the database packages?
**A:** Only if you haven't deployed since the v1.0 update. Run:
```sql
@0-setup_sysaux_spm.sql
```
This will refresh both `sysaux_spm_admin_pkg` and `sysaux_spm_mgmt_pkg` with PGA support.

**The script automatically preserves your log history:**
- Backs up existing `SYSAUX_SPM_REPORT_LOG` table
- Recreates with v1.0 structure
- Restores all historical data
- Cleans up backup after successful restore

### Q: Can I still use v1.0 commands without the master job?
**A:** Yes! The individual cleanup procedures still work:
```sql
-- Old style (still works):
EXEC sysaux_spm_admin_pkg.bulk_cleanup(
  p_mode                  => 'DROP_ONLY',
  p_target                => 'NOT_ACCEPTED',
  p_created_before_months => 6,
  p_max_pga_pct           => 75  -- Just add this new parameter
);
```

### Q: What if I don't want the master orchestrator?
**A:** Don't create/run the master job. Run cleanup jobs manually one-by-one with the enhanced PGA protection.

### Q: Will old DBMS_SCHEDULER jobs work with v1.0 packages?
**A:** Partially. They'll work but won't have:
- PGA protection (will use default 75%)
- Orchestrated parallelism
- Auto-resume capabilities

**Recommendation:** Re-create jobs using v1.0 templates for full benefits.

### Q: How do I verify what version is deployed in my database?
```sql
-- Check package compilation date
SELECT object_name, object_type, last_ddl_time
FROM dba_objects
WHERE object_name LIKE 'SYSAUX_SPM%'
ORDER BY object_name;

-- Check for v1.0 signature (PGA parameter)
SELECT text
FROM dba_source
WHERE name = 'SYSAUX_SPM_MGMT_PKG'
  AND TYPE = 'PACKAGE'
  AND LOWER(text) LIKE '%p_max_pga_pct%';
```

If you see `p_max_pga_pct` in the package spec, you have v1.0+.

---

## 🚀 Recommended Path Forward

### For This Weekend (May 2026):

1. ✅ **Use the existing v1.0 folder AS-IS** - it's already v1.0
2. ✅ **Follow WEEKEND_EXECUTION_PLAN.md** - comprehensive guide
3. ✅ **Deploy master jobs** - get full orchestration benefits
4. ✅ **Monitor with provided scripts** - proven in production

### After This Weekend:

1. **Rename folder** for clarity:
   ```bash
   mv v1.0 v1.0
   ```

2. **Update documentation references**

3. **Schedule quarterly maintenance** using same master job approach

---

## 📞 Support & Questions

- Review `DESIGN.md` for architecture deep-dive
- Review `sysaux_spm_howto.md` for all procedure options
- Review `v1.0_Release_Notes.txt` for field results from last run
- Check `p1rds/P1RDS_Action_Plan.md` for P1RDS-specific notes
- Check `pafpadm/PAFPADM_Action_Plan.md` for PAFPADM-specific notes

---

**Bottom Line:** Your code is ready for this weekend. No migration needed. Just deploy and run! 🎉
