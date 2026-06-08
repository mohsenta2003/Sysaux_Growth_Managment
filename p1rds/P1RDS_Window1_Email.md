**Subject:** P1RDS SYSAUX — Night 1 Done, Here's Where We Stand

---

Hi all,

Quick recap on the P1RDS SYSAUX work we ran last night.

As you know, the tablespace has been sitting at ~470 GB with the bulk of it (~312 GB) being stale SQL Plan Baselines that have been accumulating since 2012. We put together a parallel cleanup framework and kicked off the first maintenance window last night at 1:20 AM, running until the 6 AM cutoff.

Before the numbers — just to set context on how this is structured, the work runs in two phases:

- **Phase 1 — DROP** (where we are now, runs across multiple nightly windows): We're removing all the orphaned baseline rows from the data dictionary. This doesn't immediately free visible GB — the data is gone but Oracle still holds the blocks in the segment until we compact them.
- **Phase 2 — SHRINK** (one dedicated window, after all drops are done): This is the step that actually returns the space. We compact all four SPM segments and hand the blocks back to the tablespace — that's when the full ~312 GB shows up reclaimed. It runs online with no table locks and no impact to the application. Based on a partial shrink we saw last night on one segment, we're estimating 3–5 hours for the full thing, and we'll slot it into a dedicated window once Phase 1 is complete.

Good news on last night — it went smoothly. No errors, no application impact, FRA stayed flat at 0% the whole time. We dropped just under 6 million baselines across 10 parallel jobs. Here's a quick breakdown of where each job landed:

| Job | Date Range | Plans Dropped | Status |
|---|---|---|---|
| 2020–2012 | 2012–2020 | ~200K | Resuming next window |
| 2023 | Full year 2023 | ~700K | Resuming next window |
| 2022 Q1 | Jan–Mar 2022 | ~5.8K | Done |
| 2022 Q2 | Apr–Jun 2022 | ~1.4M | Resuming next window |
| 2022 Q3 | Jul–Sep 2022 | ~1.4M | Resuming next window |
| 2022 Q4 | Oct–Dec 2022 | ~17.6K | Done |
| 2021 Q1 | Jan–Mar 2021 | ~417K | Done |
| 2021 Q2 | Apr–Jun 2021 | ~1.1M | Resuming next window |
| 2021 Q3 | Jul–Sep 2021 | ~100K | Resuming next window |
| 2021 Q4 | Oct–Dec 2021 | ~73.5K + shrink | Done |

The "Done" jobs had smaller candidate pools and finished clean within the window. The rest were stopped gracefully at 6 AM and will pick up exactly where they left off — no re-work needed.

**Quick summary:**
Dropped: ~5.9M baselines  |  Remaining: ~99.6M  |  Space freed so far: 2.18 GB  |  Overall progress: ~5.6%

At the current pace that's roughly 9 more nightly windows to finish Phase 1. That said, there are a couple of options on the table if we want to get there faster — worth a quick discussion with the team:

- **Extend the window on weekends** — since we confirmed last night there's zero application impact, there's no technical reason the job can't run for 10–12 hours on a Saturday or Sunday instead of the weekday 4.7-hour slot. A couple of extended weekend windows could cut the remaining count roughly in half.
- **Run during low-traffic periods on weekdays** — if there are quieter stretches during the day (mid-morning, early afternoon) where the team is comfortable, we could run an additional window outside the usual overnight slot. The cleanup runs in the background and we've already shown it doesn't touch anything the app layer cares about.

Either way, happy to adjust the schedule based on what works. Just wanted to flag that the technical side gives us flexibility — it's more of a scheduling conversation at this point.

I'll send a note like this after each window. Reach out if anything looks off on your end or if you see anything worth flagging from the app side.

Thanks

---
---

**Subject:** P1RDS SYSAUX — Quick Update on How We Improved the Cleanup Framework This Weekend

---

Hi all,

One more quick note — wanted to share a change we made to the cleanup framework over the weekend that should speed things up noticeably going forward.

When we originally designed the master job, it ran the cleanup jobs **one at a time** — start job 1, wait for it to finish, start job 2, and so on. That was the safe conservative approach while we were still validating the process, but it meant we were leaving a lot of the maintenance window unused, especially in the early hours while one job was still running by itself.

This weekend we redesigned it so the master now **launches all eligible jobs at the same time** and monitors them together. Instead of sequential hand-offs, all 10 jobs start simultaneously, run in parallel across their respective date ranges, and the master watches over all of them until either the 06:00 cutoff hits or they finish on their own.

We also added a couple of smarts to keep it safe at higher parallelism:

- **Contention detection** — the master now monitors database wait events in real time. If it sees too many sessions blocked on lock waits, it automatically backs off and stops one of the running jobs to relieve the pressure. We actually saw this kick in during Night 1 — it trimmed from 10 to 8 jobs and the system ran clean for the rest of the window.
- **Hard time cutoff** — instead of tracking elapsed hours from when the job started, it now checks the actual server clock and stops everything at 06:00 CDT regardless. Cleaner and more predictable.

Bottom line: same safety, more throughput per window. Combined rate in Night 1 after things settled was around **2.4M plans per hour** across 8 parallel jobs vs roughly **375K per hour** with a single job in sequential mode — about a 6x improvement.

No action needed from anyone — just wanted to keep the team in the loop on the changes.

Thanks
