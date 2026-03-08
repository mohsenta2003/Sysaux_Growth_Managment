# SYSAUX Space Management Toolkit

[![Oracle](https://img.shields.io/badge/Oracle-19c%2B-red?logo=oracle)](https://www.oracle.com/database/)
[![PL/SQL](https://img.shields.io/badge/PL%2FSQL-Package-blue)](https://docs.oracle.com/en/database/)
[![License](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![Version](https://img.shields.io/badge/Version-1.1-brightgreen)](CHANGELOG.md)

> **Enterprise-grade PL/SQL toolkit for Oracle SYSAUX tablespace management** — Automate SQL Plan Baseline cleanup and AWR snapshot purging with space reclamation.

---

## 🎯 Problem Statement

Oracle's SYSAUX tablespace grows continuously due to:
- **SQL Plan Management (SPM)** accumulating unused/obsolete baselines
- **AWR (Automatic Workload Repository)** storing historical snapshots indefinitely
- No built-in "shrink" capability after cleanup

**This toolkit solves it** by providing automated reporting, cleanup, and space reclamation in a single, reusable package.

---

## ✨ Features

| Feature | Description |
|---------|-------------|
| 📊 **Unified Reporting** | Single command to view SPM baselines + AWR snapshots + space usage |
| 🧹 **SPM Cleanup** | Drop unused/never-executed baselines with configurable filters |
| 📦 **AWR Purge** | Remove old AWR snapshots with retention control (1-12 months) |
| ⏱️ **AWR Policy** | Set AWR retention period (days) and snapshot interval (minutes) |
| 💾 **Space Reclamation** | SHRINK SPACE CASCADE on SMB and WRH$ tables to actually free disk |
| 📝 **Audit Logging** | All operations logged to `SYSAUX_SPM_REPORT_LOG` table |
| 🔒 **Safe Mode** | `REPORT_ONLY` mode previews changes before execution |
| ⚙️ **Policy Management** | Adjust retention weeks, space budget, capture filters |

---

## 📋 Prerequisites

- Oracle Database **19c** or higher
- **SYS** or **SYSDBA** privileges
- `SERVEROUTPUT` enabled for console output

---

## 🚀 Quick Start

### 1. Clone the Repository
```bash
git clone https://github.com/your-org/sysaux-toolkit.git
cd sysaux-toolkit
```

### 2. Deploy to Database
```sql
-- Connect as SYS
sqlplus / as sysdba

-- Run setup script
@0-setup_sysaux_spm.sql
```

### 3. Run Your First Report
```sql
SET SERVEROUTPUT ON SIZE UNLIMITED
EXEC sysaux_spm_admin_pkg.report_all;
```

---

## 📖 Usage

### Health Check (Safe - No Changes)
```sql
-- Summary report
EXEC sysaux_spm_admin_pkg.report_all;

-- Detailed report with top objects
EXEC sysaux_spm_admin_pkg.report_all(NULL, 'DETAILED');
```

### SPM Baseline Cleanup
```sql
-- Preview what will be dropped
EXEC sysaux_spm_admin_pkg.run_all;

-- Drop unused baselines
EXEC sysaux_spm_admin_pkg.run_all(p_cleanup_mode => 'DROP_ONLY');

-- Drop + shrink to reclaim space
EXEC sysaux_spm_admin_pkg.run_all(p_cleanup_mode => 'DROP_AND_SHRINK');
```

### AWR Snapshot Cleanup
```sql
-- Preview (keep 6 months)
EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 6, p_mode => 'REPORT_ONLY');

-- Purge + shrink
EXEC sysaux_spm_admin_pkg.handle_awr_data(p_months_to_keep => 6, p_mode => 'PURGE_AND_SHRINK');
```

### AWR Policy Settings
```sql
-- Report current AWR policy (no changes)
EXEC sysaux_spm_admin_pkg.set_awr_policy;

-- Set AWR retention to 6 months (180 days)
EXEC sysaux_spm_admin_pkg.set_awr_policy(p_retention_days => 180, p_mode => 'APPLY');

-- Set retention to 3 months with 30-minute snapshot interval
EXEC sysaux_spm_admin_pkg.set_awr_policy(p_retention_days => 90, p_interval_minutes => 30, p_mode => 'APPLY');
```

### Bulk Cleanup (Large 500GB+ Databases)
```sql
-- Step 1: Preview not-accepted baselines older than 6 months
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_target => 'NOT_ACCEPTED', p_created_before_months => 6);

-- Step 2: Drop not-accepted baselines (safest, ~10% of space)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NOT_ACCEPTED', p_created_before_months => 6);

-- Step 3: Drop never-executed baselines older than 6 months
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'NEVER_EXECUTED', p_created_before_months => 6);

-- Step 4: Drop ALL stale baselines (created AND last_executed older than 6 months, not fixed)
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_ONLY', p_target => 'ALL_STALE', p_created_before_months => 6);

-- Step 5: Shrink after bulk drops
EXEC sysaux_spm_admin_pkg.bulk_cleanup(p_mode => 'DROP_AND_SHRINK', p_target => 'NOT_ACCEPTED', p_created_before_months => 0);
```

### Full Cleanup (SPM + AWR)
```sql
BEGIN
  sysaux_spm_admin_pkg.run_all(
    p_cleanup_mode       => 'DROP_AND_SHRINK',
    p_include_awr        => 'YES',
    p_awr_months_to_keep => 6,
    p_awr_mode           => 'PURGE_AND_SHRINK'
  );
END;
/
```

`

### Policy Adjustment
```sql
-- Adjust SPM retention and space budget
EXEC sysaux_spm_admin_pkg.mgmt(p_mode => 'ADJUST', p_retention_weeks => 26, p_space_budget_pct => 5);
```

### AWR Policy Settings
```sql
-- Report current AWR policy (no changes)
EXEC sysaux_spm_admin_pkg.set_awr_policy;

-- Set AWR retention to 6 months (180 days)
EXEC sysaux_spm_admin_pkg.set_awr_policy(p_retention_days => 180, p_mode => 'APPLY');

-- Set retention to 3 months with 30-minute snapshot interval
EXEC sysaux_spm_admin_pkg.set_awr_policy(p_retention_days => 90, p_interval_minutes => 30, p_mode => 'APPLY');

-- Set retention to 1 year
EXEC sysaux_spm_admin_pkg.set_awr_policy(p_retention_days => 365, p_mode => 'APPLY');
```

---

## 🏗️ Architecture

```
┌─────────────────────────────────────────────────────────┐
│              sysaux_spm_admin_pkg (User API)            │
│  ┌────────────┐ ┌────────┐ ┌──────┐ ┌────────────────┐  │
│  │ report_all │ │run_all │ │ mgmt │ │handle_awr_data │  │
│  └─────┬──────┘ └───┬────┘ └──┬───┘ └───────┬────────┘  │
└────────┼────────────┼─────────┼─────────────┼───────────┘
         │            │         │             │
         ▼            ▼         ▼             ▼
┌─────────────────────────────────────────────────────────┐
│           sysaux_spm_mgmt_pkg (Core Logic)              │
│         ┌─────────┐         ┌─────────┐                 │
│         │ cleanup │         │  mgmnt  │                 │
│         └────┬────┘         └────┬────┘                 │
└──────────────┼───────────────────┼──────────────────────┘
               │                   │
               ▼                   ▼
┌─────────────────────────────────────────────────────────┐
│    DBMS_SPM    │    DBMS_WORKLOAD_REPOSITORY           │
└─────────────────────────────────────────────────────────┘
               │                   │
               ▼                   ▼
┌─────────────────────────────────────────────────────────┐
│  SMB Tables (SQL$, SQLOBJ$)  │  AWR Tables (WRH$_*)    │
│                    SYSAUX TABLESPACE                    │
└─────────────────────────────────────────────────────────┘
```

---

## 📁 File Structure

```
sysaux-toolkit/
├── 0-setup_sysaux_spm.sql              # Main setup script (run this)
├── create_sysaux_spm_report_log.sql    # Log table DDL
├── sysaux_spm_mgmt_pkg.sql             # Core logic package
├── sysaux_spm_admin_pkg.sql            # User interface package
├── test_sysaux_spm_admin_pkg.sql       # Test script & examples
├── sysaux_spm_howto.md                 # How-to execution guide
├── sysaux_spm_sample_runbook.md        # Sample production runbook
├── DESIGN.md                           # Architecture & design logic
├── README.md                           # This file
└── README_pkg.md                       # Detailed package documentation
```

---

## ⚙️ Configuration Options

### SPM Cleanup Modes
| Mode | Action |
|------|--------|
| `REPORT_ONLY` | Preview only (default, safe) |
| `DROP_ONLY` | Drop unused baselines |
| `DROP_AND_SHRINK` | Drop + shrink tables |

### Bulk Cleanup Targets
| Target | What Gets Dropped | Risk |
|--------|-------------------|------|
| `NOT_ACCEPTED` | Baselines never evolved/accepted (default, safest) | Low |
| `NEVER_EXECUTED` | Baselines that have never been used by optimizer | Medium |
| `ALL_STALE` | Baselines not created or executed within cutoff, not fixed | Higher — review report first |

### AWR Modes
| Mode | Action |
|------|--------|
| `REPORT_ONLY` | Preview only (default, safe) |
| `PURGE` | Delete old snapshots |
| `PURGE_AND_SHRINK` | Delete + shrink WRH$ tables |

### AWR Policy Modes (set_awr_policy)
| Mode | Action |
|------|--------|
| `REPORT_ONLY` | Show current policy (default, safe) |
| `APPLY` | Apply new retention/interval settings |

### Retention Settings
| Parameter | Default | Description |
|-----------|---------|-------------|
| `p_retention_weeks` | 53 | SPM baseline retention (weeks) |
| `p_awr_months_to_keep` | 6 | AWR snapshot retention for purge (months) |
| `p_retention_days` | 180 | AWR policy retention (days): 30=1mo, 90=3mo, 180=6mo, 365=1yr |
| `p_interval_minutes` | NULL | AWR snapshot interval (minutes, min 10, NULL=keep current) |
| `p_space_budget_pct` | 10 | Max % of SYSAUX for SPM |

---

## 📊 Sample Output

```
============================================================
==== SYSAUX SPM ADMIN: REPORT ALL ====
============================================================
Detail Level: SUMMARY

==== SYSAUX TABLESPACE OVERVIEW ====
Total SYSAUX Size: 2.45 GB

==== SPACE BY OCCUPANT ====
SQL_MANAGEMENT_BASE          : 0.85 GB
SM/AWR                       : 1.12 GB
SM/OPTSTAT                   : 0.28 GB

==== SPM BASELINE SUMMARY ====
Total Baselines: 1,247
Never Executed: 892
Older than 1 Year: 456

==== AWR SUMMARY ====
Total Snapshots: 2,890
Snapshots older than 6 months: 1,445
WRH$ Tables Size: 0.98 GB
```

---

## 🤝 Contributing

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/new-feature`)
3. Commit changes (`git commit -m 'Add new feature'`)
4. Push to branch (`git push origin feature/new-feature`)
5. Open a Pull Request

---

## 📄 License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

---

## 🙏 Acknowledgments

- Oracle Documentation for DBMS_SPM and DBMS_WORKLOAD_REPOSITORY
- Oracle DBA community for best practices

---

## 📧 Support

For issues and feature requests, please [open an issue](https://github.com/your-org/sysaux-toolkit/issues).

---

**⭐ Star this repo if it helped you manage your SYSAUX tablespace!**
