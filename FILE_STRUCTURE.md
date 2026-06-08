# SYSAUX SPM Toolkit - File Structure Guide

## 📁 Directory Organization

```
v1.0/  (Root - Shared Core Files)
├── Core Packages (Deploy to BOTH databases)
│   ├── 0-setup_sysaux_spm.sql              # Master setup script
│   ├── create_sysaux_spm_report_log.sql    # Log table with auto-backup/restore
│   ├── sysaux_spm_admin_pkg.sql            # User API package
│   ├── sysaux_spm_mgmt_pkg.sql             # Core logic with v1.0 PGA protection
│   └── test_sysaux_spm_admin_pkg.sql       # Package testing
│
├── Documentation (Reference for both databases)
│   ├── README.md                            # Main documentation
│   ├── README_pkg.md                        # Package documentation
│   ├── DESIGN.md                            # Architecture deep-dive
│   ├── sysaux_spm_howto.md                  # Procedure reference guide
│   ├── sysaux_spm_sample_runbook.md         # Sample production runbook
│   ├── v1.0_Release_Notes.txt               # Latest version features
│   ├── WEEKEND_EXECUTION_PLAN.md            # ⭐ Step-by-step weekend guide
│   ├── WEEKEND_QUICK_CHECKLIST.md           # ⭐ Quick reference checklist
│   ├── VERSION_CHANGES_MIGRATION.md         # Version history & migration
│   └── FILE_STRUCTURE.md                    # This document
│
├── Email Templates (Communication)
│   ├── SYSAUX_SPM_Cleanup_Email.txt
│   ├── SYSAUX_SPM_Cleanup_Report_Email.txt
│   └── SYSAUX_SPM_Cleanup_Team_Update.txt
│
├── Scheduler Jobs (Optional - year-by-year automation)
│   └── submit_bulk_cleanup_job.sql          # Auto year-by-year cleanup
│
└── Reference Materials
    └── 2022-12-02-ukoug-my-sysaux-tablespace-is-full.pdf

p1rds/  (P1RDS-specific files)
├── Cleanup Jobs & Orchestration
│   ├── p1rds_cleanup_jobs.sql               # ⭐ Register 10 cleanup jobs
│   ├── p1rds_master_job.sql                 # ⭐ Master orchestrator (v1.0)
│   └── p1rds_cleanup_jobs.zip               # Backup archive
│
├── Monitoring & Reporting
│   ├── p1rds_monitor.sql                    # ⭐ Real-time monitoring
│   ├── p1rds_pre_window2_baseline.sql       # ⭐ Pre-cleanup baseline snapshot
│   ├── p1rds_post_window2_report.sql        # ⭐ Post-cleanup report
│   └── p1rds_watch.sh                       # Shell monitoring script
│
├── Execution Scripts
│   ├── p1rds_window2_run.sql                # Window 2 execution
│   └── p1rds_window3_run.sql                # Window 3 execution
│
├── Documentation & Planning
│   ├── P1RDS_Action_Plan.md                 # Detailed action plan
│   ├── P1RDS_SYSAUX_Cleanup_Plan.md         # Overall cleanup plan
│   ├── P1RDS_SYSAUX_Cleanup_Action_List.md  # Action checklist
│   ├── P1RDS_Post_Implementation_Testing.md # Post-cleanup testing
│   ├── P1RDS_Change_Ticket_Template.md      # Change ticket template
│   ├── P1RDS_Change_Ticket_Short.md         # Short change ticket
│   ├── P1RDS_Change_Ticket_Update.md        # Change ticket update
│   └── P1RDS_Change_Ticket_Window2.md       # Window 2 change ticket
│
└── Communication Templates
    ├── P1RDS_SYSAUX_Cleanup_Email.txt
    ├── P1RDS_SYSAUX_Cleanup_ALL_OLD_Email.txt
    ├── P1RDS_SYSAUX_MW_Request_Email.txt
    ├── P1RDS_SYSAUX_v16_Update_Email.txt
    ├── P1RDS_Window1_Email.md
    ├── P1RDS_Window12_Report_Email.txt
    └── P1RDS_Window2_Schedule_Email.txt

pafpadm/  (PAFPADM-specific files)
├── Cleanup Jobs & Orchestration
│   ├── pafpadm_cleanup_jobs.sql             # ⭐ Register 11 cleanup jobs
│   └── pafpadm_master_job.sql               # ⭐ Master orchestrator (v1.0)
│
├── Monitoring & Reporting
│   ├── pafpadm_monitor.sql                  # ⭐ Real-time monitoring
│   ├── pafpadm_pre_window_baseline.sql      # ⭐ Pre-cleanup baseline snapshot
│   └── pafpadm_post_window_report.sql       # ⭐ Post-cleanup report
│
├── Execution Scripts
│   └── pafpadm_window1_run.sql              # Window 1 execution
│
├── Documentation
│   └── PAFPADM_Action_Plan.md               # Detailed action plan
│
└── Communication Templates
    └── PAFPADM_SYSAUX_MW_Request_Email.txt
```

---

## 🎯 File Usage by Phase

### Phase 1: Setup (Friday - One Time)

**Deploy Core Packages (BOTH databases):**
```sql
-- From root directory (v1.0/)
@0-setup_sysaux_spm.sql   # Auto-backs up/restores logs
```

**Register Jobs (Each database):**
```sql
-- P1RDS
@p1rds/p1rds_cleanup_jobs.sql
@p1rds/p1rds_master_job.sql

-- PAFPADM
@pafpadm/pafpadm_cleanup_jobs.sql
@pafpadm/pafpadm_master_job.sql
```

---

### Phase 2: Pre-Execution Baseline (Friday)

**Take Baseline Snapshots:**
```sql
-- P1RDS
@p1rds/p1rds_pre_window2_baseline.sql

-- PAFPADM
@pafpadm/pafpadm_pre_window_baseline.sql
```

---

### Phase 3: Execution (Saturday)

**Launch Master Orchestrators:**
```sql
-- P1RDS
EXEC DBMS_SCHEDULER.RUN_JOB('P1RDS_MASTER_CLEANUP', use_current_session => FALSE);

-- PAFPADM
EXEC DBMS_SCHEDULER.RUN_JOB('PAFPADM_MASTER_CLEANUP', use_current_session => FALSE);
```

**Monitor Progress:**
```sql
-- P1RDS
@p1rds/p1rds_monitor.sql

-- PAFPADM
@pafpadm/pafpadm_monitor.sql
```

---

### Phase 4: Post-Execution Report (Sunday)

**Generate Final Reports:**
```sql
-- P1RDS
@p1rds/p1rds_post_window2_report.sql

-- PAFPADM
@pafpadm/pafpadm_post_window_report.sql
```

---

## 📦 What Gets Deployed Where

| File/Package | P1RDS | PAFPADM | Location |
|-------------|-------|---------|----------|
| `sysaux_spm_admin_pkg` | ✅ | ✅ | Root (via 0-setup) |
| `sysaux_spm_mgmt_pkg` | ✅ | ✅ | Root (via 0-setup) |
| `sysaux_spm_report_log` table | ✅ | ✅ | Root (via 0-setup) |
| Cleanup jobs (10/11) | ✅ | ✅ | p1rds/ or pafpadm/ |
| Master orchestrator | ✅ | ✅ | p1rds/ or pafpadm/ |

---

## 🔄 File Synchronization Status

### ✅ Both Databases Have Complete File Sets

**Core Files (Root):**
- ✅ All shared packages and documentation

**P1RDS Folder:**
- ✅ Cleanup jobs (10 jobs)
- ✅ Master orchestrator with v1.0 PGA protection
- ✅ Monitor script
- ✅ Pre/post baseline scripts
- ✅ Complete documentation

**PAFPADM Folder:**
- ✅ Cleanup jobs (11 jobs)
- ✅ Master orchestrator with v1.0 PGA protection
- ✅ Monitor script
- ✅ Pre/post baseline scripts (**newly created**)
- ✅ Action plan documentation

**Status:** 🟢 **Both databases fully synchronized**

---

## 🚀 Weekend Execution File Checklist

### Friday Setup Files

- [ ] `0-setup_sysaux_spm.sql` (root) - Deploy to both DBs
- [ ] `p1rds/p1rds_cleanup_jobs.sql` - P1RDS
- [ ] `p1rds/p1rds_master_job.sql` - P1RDS
- [ ] `pafpadm/pafpadm_cleanup_jobs.sql` - PAFPADM
- [ ] `pafpadm/pafpadm_master_job.sql` - PAFPADM
- [ ] `p1rds/p1rds_pre_window2_baseline.sql` - P1RDS
- [ ] `pafpadm/pafpadm_pre_window_baseline.sql` - PAFPADM

### Weekend Monitoring Files

- [ ] `p1rds/p1rds_monitor.sql` - P1RDS
- [ ] `pafpadm/pafpadm_monitor.sql` - PAFPADM

### Sunday Verification Files

- [ ] `p1rds/p1rds_post_window2_report.sql` - P1RDS
- [ ] `pafpadm/pafpadm_post_window_report.sql` - PAFPADM

---

## 📖 Key Documentation Files

**Start Here:**
1. `WEEKEND_QUICK_CHECKLIST.md` - Quick reference for weekend
2. `WEEKEND_EXECUTION_PLAN.md` - Detailed step-by-step guide

**Reference:**
3. `VERSION_CHANGES_MIGRATION.md` - What's new in v1.0
4. `v1.0_Release_Notes.txt` - Summary of features
5. `DESIGN.md` - Architecture details
6. `sysaux_spm_howto.md` - All procedure options

**Database-Specific:**
7. `p1rds/P1RDS_Action_Plan.md` - P1RDS specific plan
8. `pafpadm/PAFPADM_Action_Plan.md` - PAFPADM specific plan

---

## 💾 Backup Strategy

**Before Deployment:**
```bash
# Optional: Create backup of entire v1.0 directory
tar -czf sysaux_v1.0_backup_$(date +%Y%m%d).tar.gz v1.0/
```

**During Deployment:**
- Log table auto-backed up by `create_sysaux_spm_report_log.sql`
- All historical data preserved automatically

---

## 🎯 Quick Navigation

**Need to...**
- **Deploy packages?** → Run `0-setup_sysaux_spm.sql` from root
- **Set up jobs?** → Go to `p1rds/` or `pafpadm/` folder, run cleanup_jobs.sql + master_job.sql
- **Monitor progress?** → Use `p1rds/p1rds_monitor.sql` or `pafpadm/pafpadm_monitor.sql`
- **Check baseline?** → Use pre_window scripts before, post_window scripts after
- **Understand v1.0?** → Read `v1.0_Release_Notes.txt` or `VERSION_CHANGES_MIGRATION.md`
- **Weekend guide?** → Start with `WEEKEND_QUICK_CHECKLIST.md`

---

**Last Updated:** May 22, 2026  
**Version:** v1.0 (Smart PGA Orchestration)  
**Status:** ✅ Ready for weekend execution
