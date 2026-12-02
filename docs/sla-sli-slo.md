# SLA, SLI, SLO and Error Budget

How to measure reliability and decide how much failure is acceptable. Examples use the `expense` stack (ALB, frontend, backend, MySQL) and the metrics Prometheus already collects.

Status: written from standard SRE practice and your handwritten notes. The PromQL examples have not been run against your deployment. Check each metric name in the Prometheus UI before using it in an alert.

## Contents

1. [The three terms in one minute](#1-the-three-terms-in-one-minute)
2. [Downtime table (30 days)](#2-downtime-table-30-days)
3. [Error budget](#3-error-budget)
4. [Choosing SLIs](#4-choosing-slis)
5. [Worked example for the expense app](#5-worked-example-for-the-expense-app)
6. [SLIs in Prometheus](#6-slis-in-prometheus)
7. [Alerting on the error budget](#7-alerting-on-the-error-budget)
8. [Hands-on lab](#8-hands-on-lab)
9. [Common mistakes](#9-common-mistakes)
10. [Interview cheat sheet](#10-interview-cheat-sheet)
11. [Burn time, downtime and alert windows (worked examples)](#11-burn-time-downtime-and-alert-windows-worked-examples)
12. [What companies take care of in practice](#12-what-companies-take-care-of-in-practice)

---

## 1. The three terms in one minute

| Term | Full name | What it is | Who it is for |
|---|---|---|---|
| **SLI** | Service Level Indicator | A **measurement** of how the service behaves | Engineers |
| **SLO** | Service Level Objective | The **internal target** for an SLI | The team |
| **SLA** | Service Level Agreement | The **promise** to customers, with consequences if broken | Customers, business |

How they connect:

```
SLI  = what you measure        "99.7% of requests succeeded this month"
SLO  = what you aim for        "99.5% of requests should succeed"
SLA  = what you promise        "99% availability, or you get a credit"
```

From your notes:

```
SLA -> 99% promise
SLO -> 99.5%
```

**The SLO is stricter than the SLA.** If the promise is 99% and the team aims for 99.5%, the team gets a warning and time to fix things before the promise is broken.

```
100%  --------------------------------------------
99.5% ---- SLO (internal target, warn here)
99.0% ---- SLA (customer promise, penalty below here)
```

| | SLI | SLO | SLA |
|---|---|---|---|
| Is a number you measure | Yes | No, it is a target for that number | No, it is a contract |
| Consequence if missed | None by itself | Team slows features and fixes reliability | Refund, credit or penalty |
| Typical owner | SRE / platform | SRE and product | Business and legal |
| Example | 99.7% | 99.5% | 99% |

Not every service has an SLA. Internal services usually have an SLO and no SLA. Never set an SLA before you have measured SLIs for a while.

---

## 2. Downtime table (30 days)

Base: 30 days = 30 x 24 x 60 = **43,200 minutes**.

Formula:

```
allowed downtime = total minutes x (100% - availability)
```

| Availability (UP) | Error | Downtime in 30 days | In hours |
|---|---|---|---|
| 95% | 5% | 2,160 minutes | 36 hours |
| 98% | 2% | 864 minutes | 14.4 hours |
| 99% | 1% | 432 minutes | 7.2 hours |
| 99.5% | 0.5% | 216 minutes | 3.6 hours |
| 99.6% | 0.4% | 172.8 minutes | 2.88 hours |
| 99.9% | 0.1% | 43.2 minutes | 0.72 hours |
| 99.95% | 0.05% | 21.6 minutes | 0.36 hours |
| 99.99% | 0.01% | 4.32 minutes | 0.07 hours (about 4 min 19 s) |
| 99.999% | 0.001% | 0.432 minutes | about 26 seconds |

The rows from 95% to 99.99% match your notes. I added 99.95% and 99.999%, and the hours column.

### Same targets over a year

Base: 365 days = 525,600 minutes.

| Availability | Downtime per year |
|---|---|
| 99% | 5,256 minutes (87.6 hours) |
| 99.5% | 2,628 minutes (43.8 hours) |
| 99.9% | 525.6 minutes (8.76 hours) |
| 99.99% | 52.56 minutes |

### What each extra nine costs

Each extra "9" cuts allowed downtime by 10 times, and the cost rises steeply: more redundancy, more automation, faster on-call. Going from 99.5% to 99.9% for the expense lab app would mean Multi-AZ everything, which the lab does not have (one frontend, one backend, one MySQL VM). Pick the lowest target your users accept.

---

## 3. Error budget

**Error budget = 100% - SLO.** It is the amount of failure you are allowed.

From your notes:

```
SLO -> 99.5%
error budget -> 0.5%
```

Two ways to read 0.5%:

| View | Value |
|---|---|
| Time (30 days) | 216 minutes (3.6 hours) of downtime |
| Requests | 5 failed requests out of every **1,000** |

> **Correction to your notes.** The notes say "We are allowed 5 out of 100 requests failure". That is 5%, which matches a **95%** SLO. For a 99.5% SLO, 0.5% is **5 out of 1,000** (or 1 out of 200). Check with: 0.5 / 100 = 0.005 = 5 / 1,000.

Request-based budget examples:

| SLO | Error budget | Failures allowed per 1,000 | Per 1,000,000 requests |
|---|---|---|---|
| 95% | 5% | 50 | 50,000 |
| 99% | 1% | 10 | 10,000 |
| 99.5% | 0.5% | 5 | 5,000 |
| 99.9% | 0.1% | 1 | 1,000 |
| 99.99% | 0.01% | 0.1 | 100 |

### How teams use it

| Budget state | Action |
|---|---|
| Plenty left | Ship features, run experiments, deploy often |
| Running low | Slow releases, add tests, review risky changes |
| Exhausted | Freeze feature releases and work on reliability until it recovers |

The budget turns "should we be more careful?" into a number both developers and operations can agree on.

### Worked example

SLO 99.5% over 30 days (216 minutes of budget):

| Event | Downtime | Budget used | Left |
|---|---|---|---|
| Bad deploy on day 3 | 20 min | 9.3% | 196 min |
| MySQL restart on day 10 | 8 min | 3.7% | 188 min |
| Certificate expired on day 18 | 120 min | 55.6% | 68 min |
| Network issue on day 25 | 70 min | 32.4% | **-2 min** |

By day 25 the budget is exceeded. The SLO is missed for the month, and the team pauses feature work. The SLA (99% = 432 minutes) is still safe, because 218 minutes of downtime is under 432. That gap is the reason for an SLO stricter than the SLA.

---

## 4. Choosing SLIs

An SLI is a ratio of good events to all events:

```
SLI = good events / valid events x 100%
```

| Type | Question | Good event |
|---|---|---|
| Availability | Did the request succeed? | HTTP status below 500 |
| Latency | Was it fast enough? | Response under 500 ms |
| Correctness | Was the data right? | Result matches expectation |
| Freshness | Is the data recent? | Updated within 5 minutes |
| Durability | Is stored data intact? | Backup restores cleanly |

Start with **availability** and **latency**. Pick SLIs users can feel: a user cares that the page loads, not that CPU is at 40%.

| Not an SLI | Why |
|---|---|
| CPU or memory usage | A cause, not a user experience. Useful for debugging (white box) |
| `up == 1` of one exporter | Shows the scrape worked, not that users are served |

SLIs measure from the **user's side**, which matches **black box** monitoring (see `service-discovery-and-relabeling.md`, section 8). White box metrics explain a breach. They are not the SLI.

---

## 5. Worked example for the expense app

User journey: open `https://expense.vosukula.online`, then add and list expenses through the backend and MySQL.

| | Definition |
|---|---|
| **SLI 1: availability** | Percent of probes to `https://expense.vosukula.online` that succeed (`probe_success`) |
| **SLI 2: latency** | Percent of probes that finish in under 1 second (`probe_duration_seconds`) |
| **SLI 3: redirect** | Percent of HTTP probes that redirect to HTTPS correctly (`alb_redirect`) |

| | Target |
|---|---|
| **SLO 1** | 99.5% of probes succeed over 30 days |
| **SLO 2** | 95% of probes finish under 1 second over 30 days |
| **SLA** | None for a lab. If a customer-facing version existed: 99% availability, with a service credit below it |

Why these numbers for a lab: the stack has no redundancy (one VM per tier), so 99.5% (3.6 hours per month) is already hard. Targeting 99.9% would need a redesign.

---

## 6. SLIs in Prometheus

The stack already collects black box metrics from `blackbox_exporter` (job `blackbox_http`, label `probe="alb"`). Metric names below are the standard `blackbox_exporter` ones.

### 6.1 Availability SLI

Probes run every 15 seconds, and `probe_success` is `1` or `0`, so the average is the success ratio:

```promql
# Availability over the last 30 days (0 to 1)
avg_over_time(probe_success{job="blackbox_http", probe="alb"}[30d])
```

Percent:

```promql
100 * avg_over_time(probe_success{job="blackbox_http", probe="alb"}[30d])
```

Note: a 30 day range query is heavy and needs 30 days of retention. Prometheus keeps 15 days by default, so for a 30-day SLO either raise retention (`--storage.tsdb.retention.time=35d`) or use a shorter window such as 7 days for the lab.

Shorter, lab-friendly window:

```promql
100 * avg_over_time(probe_success{job="blackbox_http", probe="alb"}[7d])
```

### 6.2 Latency SLI

Probe duration is a gauge, not a histogram, so use a condition:

```promql
# Percent of probes under 1 second, last 7 days
100 * avg_over_time((probe_duration_seconds{job="blackbox_http", probe="alb"} < bool 1)[7d:15s])
```

`< bool 1` returns 1 or 0 for each sample. The `[7d:15s]` is a subquery that steps through the history every 15 seconds. It is expensive over long windows, so use a recording rule (6.4).

### 6.3 Request-based SLI (if the app exposes status codes)

This is the more usual SLI in real services: good requests over all requests. It needs a counter with an HTTP status label. **The expense backend's metric names are not documented here, so check them first** (in the UI, search for names beginning `expense_` or `http_`). Generic form:

```promql
# good = non-5xx, total = all requests; replace the metric and label names with yours
sum(rate(http_requests_total{job="backend", status!~"5.."}[5m]))
/
sum(rate(http_requests_total{job="backend"}[5m]))
```

Request-based SLIs are fairer than probe-based ones when traffic is uneven, because 1 failure at 3 AM is not weighted the same as 1 failure at noon.

### 6.4 Recording rules

Pre-compute SLIs so dashboards and alerts stay fast:

```yaml
groups:
  - name: sli
    interval: 30s
    rules:
      - record: sli:availability:ratio_5m
        expr: avg_over_time(probe_success{job="blackbox_http", probe="alb"}[5m])

      - record: sli:availability:ratio_1h
        expr: avg_over_time(probe_success{job="blackbox_http", probe="alb"}[1h])

      - record: sli:availability:ratio_6h
        expr: avg_over_time(probe_success{job="blackbox_http", probe="alb"}[6h])

      - record: sli:availability:ratio_7d
        expr: avg_over_time(probe_success{job="blackbox_http", probe="alb"}[7d])
```

Save in a rules file and add it under `rule_files:` in `prometheus.yml`. Check with `promtool check rules <file>`.

### 6.5 Error budget remaining

For a 99.5% SLO (budget 0.005):

```promql
# Fraction of the error budget still unused (1 = full, 0 = spent, below 0 = overspent)
1 - ((1 - sli:availability:ratio_7d) / 0.005)
```

Example: availability 99.8% gives `1 - (0.002 / 0.005) = 0.6`, so 60% of the budget is left.

---

## 7. Alerting on the error budget

Alerting when "availability is below the SLO" fires too late, because the month is already ruined. Alert on how **fast** the budget is being used instead. That speed is the **burn rate**:

```
burn rate = current error rate / error budget
```

- Burn rate 1 = the budget lasts exactly the whole window.
- Burn rate 10 = the budget is gone in one tenth of the window.

For SLO 99.5% (budget 0.005):

| Current error rate | Burn rate | 30-day budget lasts |
|---|---|---|
| 0.5% | 1 | 30 days |
| 5% | 10 | 3 days |
| 7.2% | 14.4 | 50 hours (about 2 days) |
| 50% | 100 | 7.2 hours |

### Multi-window alerts

Use two windows so a short blip does not page someone and a slow leak is still caught.

| Severity | Long window | Short window | Burn rate | Budget used in the long window |
|---|---|---|---|---|
| Page (urgent) | 1 hour | 5 minutes | 14.4 | 2% |
| Page | 6 hours | 30 minutes | 6 | 5% |
| Ticket | 3 days | 6 hours | 1 | 10% |

Example for the urgent page (SLO 99.5%, budget 0.005; threshold = 14.4 x 0.005 = 0.072):

```yaml
groups:
  - name: slo-alerts
    rules:
      - alert: ErrorBudgetBurnFast
        expr: |
          (1 - sli:availability:ratio_1h) > (14.4 * 0.005)
          and
          (1 - sli:availability:ratio_5m) > (14.4 * 0.005)
        for: 2m
        labels:
          severity: critical
        annotations:
          summary: "Burning the 30-day error budget at 14x the sustainable rate"
```

Both windows must exceed the threshold. The short window makes the alert clear soon after the problem is fixed. The thresholds follow the Google SRE Workbook's multiwindow, multi-burn-rate approach. Adjust the numbers to your own SLO.

For the lab a simpler alert is enough to start: `probe_success == 0` for 2 minutes (see `service-discovery-and-relabeling.md`, section 8.5).

Section 11 explains burn time, downtime and the short and long windows step by step, with timelines.

---

## 8. Hands-on lab

Cost note: the stack's ALB and four `t3.micro` VMs bill hourly. Run `terraform destroy` when you finish.

### Lab 1: Do the downtime math by hand

1. Pick an SLO (for example 99.7%) and a 30-day window (43,200 minutes).
2. Compute the budget: `43,200 x 0.003 = 129.6 minutes`.
3. Check it against section 2's formula with 3 other targets.

### Lab 2: Measure the availability SLI

1. Make sure the `blackbox_http` job is up (Status > Targets).
2. Run in the Prometheus UI:

```promql
100 * avg_over_time(probe_success{job="blackbox_http", probe="alb"}[1h])
```

Expect 100 if the site has been up all hour.

### Lab 3: Spend some error budget on purpose

1. On the frontend VM: `sudo systemctl stop nginx`, then wait 5 minutes.
2. Run the 1 hour availability query again.
3. Start nginx: `sudo systemctl start nginx`.

Expect about `100 x (1 - 5/60)` = 91.7 if the outage lasted 5 of the last 60 minutes. Work out how much of a 216-minute monthly budget 5 minutes uses (about 2.3%).

### Lab 4: Add the recording rules and the budget query

1. Save the rules from section 6.4 to `/etc/prometheus/rules/sli.yml`.
2. Add under `prometheus.yml`:

```yaml
rule_files:
  - /etc/prometheus/rules/*.yml
```

3. Run `promtool check rules /etc/prometheus/rules/sli.yml`, then `promtool check config /etc/prometheus/prometheus.yml`, then `sudo systemctl reload prometheus`.
4. Query `sli:availability:ratio_1h` and the error budget query from 6.5.

### Lab 5: Trigger the burn rate alert

1. Add the `ErrorBudgetBurnFast` rule.
2. Stop nginx for about 10 minutes.
3. Watch **Alerts** in the UI go pending, then firing.
4. Start nginx and watch it resolve.

---

## 9. Common mistakes

1. **Mixing up SLA and SLO.** The SLA is the promise with consequences. The SLO is the stricter internal goal.
2. **Setting the SLO at 100%.** It is impossible and leaves no error budget, so nothing can ever change.
3. **Setting an SLA before measuring.** Measure SLIs for weeks first.
4. **Using CPU or memory as an SLI.** These explain problems. They do not measure user experience.
5. **Alerting when the SLO is already missed.** Alert on burn rate instead.
6. **Treating `up` as availability.** `up == 1` only means the scrape worked. A black box probe tests what the user sees.
7. **Ignoring planned maintenance rules.** Decide in advance whether planned downtime counts against the budget. Most SLAs exclude it. Most SLOs include it, because users still cannot reach the service.
8. **Wrong time window.** Say whether the window is 30 days, 28 days or a calendar month, and keep it the same everywhere.
9. **Short Prometheus retention.** A 30-day SLO query needs more than 30 days of data. The default retention is 15 days.
10. **Per-request math done with percent errors.** 0.5% is 5 in 1,000, not 5 in 100.

---

## 10. Interview cheat sheet

- **SLI, SLO, SLA?** The SLI is the measurement. The SLO is the internal target for it. The SLA is the customer promise, with penalties.
- **Why is the SLO stricter than the SLA?** To get an early warning and time to react before the promise is broken.
- **What is an error budget?** 100% minus the SLO. The amount of unreliability you can spend. A 99.5% SLO gives 0.5%: 216 minutes in 30 days, or 5 failures in every 1,000 requests.
- **What happens when the budget is spent?** Pause feature releases and work on reliability until it recovers.
- **How do you calculate allowed downtime?** Total minutes x (100% - availability). For 99.9% over 30 days: 43,200 x 0.001 = 43.2 minutes.
- **What makes a good SLI?** A ratio of good to valid events that reflects user experience, such as successful requests over all requests.
- **What is burn rate?** How fast the budget is being used compared with the sustainable rate. Burn rate 1 uses the budget exactly over the window. 14.4 uses 2% of a 30-day budget in an hour.
- **Why use two windows in alerts?** The long window avoids paging on a short blip, and the short window lets the alert clear soon after recovery.
- **Which monitoring type feeds SLIs?** Mostly black box (probes) or request metrics from the load balancer or app. White box metrics explain why an SLO was missed.
- **Does 99.9% mean the same for a year?** Yes, as a percentage. In time it is 8.76 hours per year, or 43.2 minutes per 30 days.

---

## 11. Burn time, downtime and alert windows (worked examples)

**In one line:** downtime spends the error budget. Burn rate says how fast. Burn time says how long until it is gone. Two windows decide when to alert.

All examples use one SLO so the numbers stay comparable:

| Setting | Value |
|---|---|
| SLO | 99.5% availability |
| Window | 30 days = 720 hours = 43,200 minutes |
| Error budget | 0.5% = 0.005 |
| Budget in minutes | 43,200 x 0.005 = **216 minutes** of full downtime |

### 11.1 The words

| Term | Meaning | Example |
|---|---|---|
| **Downtime** | Time the service fails requests | MySQL is down for 10 minutes |
| **Error rate** | Share of requests (or probes) that fail in some period | 4 of 20 probes failed = 20% |
| **Burn rate** | Error rate divided by the error budget. How many times faster than "sustainable" you are spending the budget | 5% / 0.5% = 10 |
| **Burn time** | How long until the whole budget is gone at the current burn rate | 30 days / 10 = 3 days |
| **Long window** | A long look-back (1 hour, 6 hours, 3 days). It shows the problem is real and big enough to matter | "Over the last hour, 10% failed" |
| **Short window** | A short look-back (5 minutes, 30 minutes). It shows the problem is happening **now** | "Over the last 5 minutes, 60% failed" |
| **5-minute window** | The short window paired with the 1-hour long window in the urgent alert | `ratio_5m` |

### 11.2 Formulas

```
error rate    = 1 - availability                 (for the window you look at)
burn rate     = error rate / error budget        (budget = 1 - SLO)
burn time     = SLO window / burn rate
budget used   = burn rate x (alert window / SLO window)
downtime cost = downtime minutes / budget minutes    (full outage)
```

Burn rate 1 means the budget lasts exactly 30 days. Burn rate 10 means 3 days. Burn rate 200 (a full outage at this SLO) means 3.6 hours, which is the same as the 216 budget minutes.

### 11.3 Burn time table (SLO 99.5%, 30 days)

| Error rate | Burn rate | Budget is gone in | Meaning |
|---|---|---|---|
| 0.25% | 0.5 | 60 days | Safe: the budget lasts longer than the window |
| 0.5% | 1 | 30 days | Exactly on budget |
| 1% | 2 | 15 days | Will miss the SLO |
| 2.5% | 5 | 6 days | Needs attention this week |
| 5% | 10 | 3 days | Needs attention today |
| 7.2% | 14.4 | 50 hours (about 2 days) | The urgent paging threshold |
| 10% | 20 | 36 hours | Urgent |
| 36% | 72 | 10 hours | Emergency |
| 100% (full outage) | 200 | 3.6 hours (216 minutes) | Emergency |

Check one row: 5% / 0.5% = 10, and 30 days / 10 = 3 days.

### 11.4 Downtime against the budget (SLO 99.5%, 216 budget minutes)

For a full outage:

| Downtime | Budget used | Budget left |
|---|---|---|
| 1 minute | 0.46% | 99.54% |
| 5 minutes | 2.3% | 97.7% |
| 10 minutes | 4.6% | 95.4% |
| 30 minutes | 13.9% | 86.1% |
| 60 minutes | 27.8% | 72.2% |
| 216 minutes | 100% | 0% |

For a partial outage, multiply by the error rate. If half of the requests fail for 60 minutes, that costs `60 x 0.5 = 30` full-outage minutes, which is 13.9% of the budget.

Same outage with a different SLO (a 10-minute full outage):

| SLO | Budget (minutes) | Budget used by 10 minutes of downtime |
|---|---|---|
| 99% | 432 | 2.3% |
| 99.5% | 216 | 4.6% |
| 99.9% | 43.2 | 23.1% |
| 99.99% | 4.32 | **231%** (the whole budget, twice over) |

### 11.5 Why two windows: three timelines

The urgent alert needs **both** windows over the threshold:

```
alert fires only if:
  long window  (1 hour)   error rate > 7.2%      (burn rate 14.4 x 0.005)
  AND
  short window (5 minutes) error rate > 7.2%
```

#### Case A: a 3-minute blip

Everything is fine, then the service is fully down for 3 minutes, then it recovers.

| Window | Error rate | Over 7.2%? |
|---|---|---|
| Last 5 minutes (right after the blip) | 3 / 5 = 60% | Yes |
| Last 1 hour | 3 / 60 = 5% | **No** |

Result: **no alert.** The long window says the problem is too small to matter. 3 minutes of downtime costs 3 / 216 = 1.4% of the budget. Nobody needs waking up.

#### Case B: a real outage

The service goes fully down and stays down.

| Minutes of downtime | 5-minute window | 1-hour window | Alert? |
|---|---|---|---|
| 1 | 20% (over) | 1.7% | No |
| 4 | 80% (over) | 6.7% | No |
| **4.32** | 86% (over) | **7.2%** | Threshold reached |
| 5 | 100% (over) | 8.3% (over) | **Yes** (after the `for:` wait) |

Why 4.32 minutes: the 1-hour window needs `60 minutes x 7.2% = 4.32 minutes` of failures. The 5-minute window crosses 7.2% much sooner, after about 22 seconds, so the long window is the one that decides. With `for: 2m` in the rule, the page arrives roughly 6 to 7 minutes after the outage starts. By then it has used about 2% of the monthly budget (4.32 / 216).

#### Case C: recovery after a 10-minute outage

The service was down for 10 minutes and is fixed at minute 10.

| Alert design | When does it stop firing? |
|---|---|
| **Long window only** (1 hour) | About 56 minutes after the fix. The 10 minutes of failures stay in the last hour until they slide out and the error rate drops below 7.2%. The team gets paged about a problem that is already fixed |
| **Long and short window** (1 hour and 5 minutes) | About 5 minutes after the fix. The 5-minute window no longer shows errors, so the alert clears |

That is the job of each window:

| Window | Protects you from |
|---|---|
| Long (1 hour) | Paging for tiny blips (Case A) |
| Short (5 minutes) | Alerts that stay on long after the fix (Case C) |

### 11.6 The 5-minute window with 15-second probes

In this stack Prometheus probes every 15 seconds, so each window holds a fixed number of probes:

| Window | Probes | One failed probe equals |
|---|---|---|
| 5 minutes | 20 | 5% |
| 30 minutes | 120 | 0.83% |
| 1 hour | 240 | 0.42% |
| 6 hours | 1,440 | 0.07% |

Consequences for the 7.2% threshold:
- In the 5-minute window, **1 failed probe (5%) stays under the threshold, 2 failed probes (10%) go over.** A single dropped probe cannot trigger the short window by itself.
- In the 1-hour window, you need more than 17.28 failed probes, so **18 failed probes = 4.5 minutes** of full outage.
- Few probes means jumpy percentages. This is why the alert also has `for: 2m`, and why a 5-minute window is the smallest worth using with 15-second probes.

### 11.7 The three alert levels for SLO 99.5%

| Level | Burn rate | Error rate threshold (burn rate x 0.005) | Long window | Short window | Budget used in the long window | Action |
|---|---|---|---|---|---|---|
| Page now | 14.4 | 7.2% | 1 hour | 5 minutes | 2% | Wake someone |
| Page | 6 | 3% | 6 hours | 30 minutes | 5% | Page during working hours or on call |
| Ticket | 1 | 0.5% | 3 days | 6 hours | 10% | Open a ticket |

Budget used in the long window follows `burn rate x (window / 30 days)`: for the first row, `14.4 x (1 hour / 720 hours) = 2%`.

How each catches a different failure:

| Failure | Which alert fires first | When |
|---|---|---|
| Full outage | Page now | After about 4.3 minutes of failures, plus the `for:` wait |
| 20% of requests failing | Page now (20% > 7.2%) | After 60 x 7.2 / 20 = 21.6 minutes |
| 5% errors, steady | Page (6 hours and 30 minutes) | When the 6-hour window average passes 3%: after 3.6 hours. The budget would be gone in 3 days |
| 0.6% errors, steady | Ticket (3 days and 6 hours) | After about 2.5 days. The budget would last 25 days, so it is slow and cheap to fix |

Different failures need different speeds of response. That is why there are three levels and not one.

### 11.8 PromQL

Reuse the recording rules from section 6.4. Add two more for the other levels:

```yaml
- record: sli:availability:ratio_30m
  expr: avg_over_time(probe_success{job="blackbox_http", probe="alb"}[30m])

- record: sli:availability:ratio_3d
  expr: avg_over_time(probe_success{job="blackbox_http", probe="alb"}[3d])
```

Current burn rate over the last hour:

```promql
(1 - sli:availability:ratio_1h) / 0.005
```

Burn time in hours at that rate (720 hours is the 30-day window). It returns `+Inf` when nothing is failing, which is correct:

```promql
720 / ((1 - sli:availability:ratio_1h) / 0.005)
```

Budget used by the last hour, as a fraction of the 30-day budget:

```promql
((1 - sli:availability:ratio_1h) / 0.005) * (1 / 720)
```

The second alert level (6 hours and 30 minutes, burn rate 6, threshold 6 x 0.005 = 0.03):

```yaml
- alert: ErrorBudgetBurnSlow
  expr: |
    (1 - sli:availability:ratio_6h) > (6 * 0.005)
    and
    (1 - sli:availability:ratio_30m) > (6 * 0.005)
  for: 15m
  labels:
    severity: warning
  annotations:
    summary: "Burning the 30-day error budget at 6x the sustainable rate"
```

The first level (`ErrorBudgetBurnFast`, 1 hour and 5 minutes) is in section 7. Changing the SLO means changing the `0.005` in every rule. Use `1 - SLO` for the new budget.

### 11.9 Lab: watch the windows work

Cost note: run `terraform destroy` at the end of the day.

1. Make sure the recording rules and `ErrorBudgetBurnFast` from section 6.4 and section 7 are loaded.
2. **Case A:** run `sudo systemctl stop nginx` on the frontend VM for 3 minutes, then `sudo systemctl start nginx`. In the UI, run `1 - sli:availability:ratio_5m` and `1 - sli:availability:ratio_1h`. Expect about 0.6 and 0.05. The alert stays inactive.
3. Wait an hour for the window to clear (or use a fresh stack).
4. **Case B:** stop nginx for about 10 minutes. Watch `1 - sli:availability:ratio_1h` rise past 0.072 near minute 4.3, then the alert go **pending** and **firing**.
5. **Case C:** start nginx. Watch `1 - sli:availability:ratio_5m` fall to 0 within about 5 minutes and the alert resolve, while `ratio_1h` is still elevated.
6. Run the burn rate and burn time queries from 11.8 at each step and compare them with the tables.

Expected values are approximate, because probes run every 15 seconds and the windows move continuously.

### 11.10 Quick answers

| Question | Answer |
|---|---|
| What is burn rate? | Error rate divided by the error budget |
| What is burn time? | SLO window divided by burn rate. How long until the budget is gone |
| How much downtime does 99.5% allow in 30 days? | 216 minutes |
| What burn rate gives a 2-day budget at a 30-day window? | 30 / 2 = 15 (the standard urgent page uses 14.4, about 50 hours) |
| Why a long window? | To ignore blips that cost almost nothing |
| Why a short window? | So the alert clears soon after the problem is fixed, and confirms it is happening now |
| Why is the short window 5 minutes? | Enough probes to be meaningful (20 at 15 seconds each), short enough to react |
| Does one failed probe page someone? | No. It is 5% of the 5-minute window, under the 7.2% threshold |

---

## 12. What companies take care of in practice

**In one line:** the maths is the easy part. Companies spend their effort on agreeing targets, measuring honestly, and acting on the numbers.

These are the common practices. Details differ by company, size and industry. The numbers in the examples are illustrations, not standards.

### 12.1 Pick SLOs people will use

| Practice | Why |
|---|---|
| **Few SLOs per service**, usually 1 to 3 (availability, latency, sometimes freshness or correctness) | Many SLOs nobody reads. A small set gets reviewed |
| **Start from user journeys** (login, checkout, add expense), not from servers | The SLO then matches what users feel |
| **Set the first SLO from measured history**, then tighten it | A target nobody has ever met is ignored |
| **Tier the services** (for example tier 0 critical, tier 3 internal tool) with a default SLO per tier | Not everything needs 99.99%, and every extra nine costs more |
| **Agree the SLO with product and business**, not only engineering | It sets how much reliability the company pays for |

Example tiering (illustrative):

| Tier | Example service | Typical availability SLO | On-call |
|---|---|---|---|
| 0 | Payments, login | 99.95% to 99.99% | 24x7, page immediately |
| 1 | Main customer app (the expense app in a real company) | 99.9% | 24x7 |
| 2 | Internal tools, reports | 99.5% | Business hours |
| 3 | Batch jobs, dev tools | 99% or best effort | Ticket only |

### 12.2 Write down exactly how it is measured

Most arguments about SLOs are really arguments about measurement. Document these once, in one place:

| Decide | Example answer for the expense app |
|---|---|
| What counts as a **valid** event | Probes and requests to `https://expense.vosukula.online`, excluding health checks from the ALB itself |
| What counts as **good** | HTTP status below 500, and finished in under 1 second (for the latency SLI) |
| **Where** it is measured | `blackbox_exporter` probes (outside view), later ALB metrics as well |
| **Window** | Rolling 30 days (or calendar month, but pick one) |
| **Planned maintenance** | Counts against the SLO. Excluded from the SLA, if the contract says so |
| **Who owns** the SLO | Named team, with a named reviewer |
| **Data source** and retention | Prometheus, retention long enough for the window (section 6.1) |

Measure from where users are. Server-side metrics miss failures that never reach the server (DNS, network, load balancer, expired certificate). That is why black box probes and load balancer metrics are common SLI sources. Many companies use both, and an SLO is "breached" when the user-facing one says so.

### 12.3 Keep the SLA safe and separate

| Practice | Why |
|---|---|
| **Internal SLO stricter than the SLA** (for example SLO 99.9%, SLA 99.5%) | Warning time before a penalty |
| **Legal and finance review the SLA wording** | Percentages, windows and exclusions have money attached |
| **Define exclusions** (planned maintenance, customer-caused issues, force majeure, third-party outages) | Avoids disputes |
| **Define the measurement and the claim process** (who measures, how long the customer has to claim) | The customer needs a clear way to ask for a credit |
| **Define the remedy** | Usually service credits, not cash |
| **Keep audit evidence** (monthly availability reports, incident records) | Needed to prove the number to a customer or auditor |

Example credit scheme (illustrative):

| Monthly availability | Credit |
|---|---|
| 99.9% or higher | None |
| 99.0% to below 99.9% | 10% of the monthly fee |
| 95.0% to below 99.0% | 25% |
| Below 95.0% | 50% |

Many cloud providers publish their SLAs in this style. **Check each provider's current SLA page for the real numbers**, because they differ by service and change over time.

### 12.4 Know your dependencies (composite availability)

Your service is only as available as everything it needs. When tiers depend on each other in a chain, the availabilities **multiply**:

```
chain availability = A1 x A2 x A3 x ...
```

The expense app needs the load balancer, frontend, backend and MySQL to all work:

| Component (illustrative) | Availability |
|---|---|
| Frontend VM | 99.9% |
| Backend VM | 99.9% |
| MySQL VM | 99.9% |
| **Chain of three** | 0.999 x 0.999 x 0.999 = **99.70%** |

At 99.70%, 30-day downtime is 43,200 x 0.003 = about **130 minutes**. So you cannot honestly promise 99.9% from three 99.9% parts in a chain.

Ways companies raise the number:

| Method | Effect |
|---|---|
| Redundancy (2 or more copies behind a load balancer) | Two independent 99% copies fail together only 0.01 x 0.01 = 0.01%, giving about 99.99%. Real failures are rarely fully independent, so the real figure is lower |
| Multi-AZ for databases | A standby takes over when the primary fails |
| Remove a dependency from the critical path | Cache the data, queue the request, degrade gracefully |
| Timeouts, retries with backoff and circuit breakers | A slow dependency does not take everything down |

The lab stack has one VM per tier, so a realistic SLO is about 99.5%. Higher targets need redundancy first.

**Also check third-party SLAs.** Your SLA to customers cannot be higher than the combined SLAs of what you depend on (cloud, payment provider, DNS, auth provider).

### 12.5 Write an error budget policy

An error budget is only useful if everyone agrees in advance what happens when it runs low. Companies write this down and get engineering and product leaders to sign it:

| Budget state | Typical agreed action |
|---|---|
| More than 50% left | Normal release pace |
| 25% to 50% left | Extra review for risky changes, more testing |
| Below 25% | Release only fixes and reliability work |
| Exhausted | Feature freeze until the budget recovers or leadership approves an exception |
| One incident used more than 20% of the budget | Mandatory postmortem with action items |

The policy also names who may grant an exception, and how it is recorded. Without it, the budget becomes a number on a dashboard that nobody acts on.

### 12.6 Alerting practices

| Practice | Why |
|---|---|
| **Alert on burn rate with two windows** (section 11), not on the raw SLO | Early warning, few false pages |
| **Page only on user-visible impact** | Pages for CPU at 90% with no user impact wear out the on-call person |
| **Severity levels with different responses** (page, ticket, log) | Slow leaks become tickets, outages become pages |
| **Every alert has a runbook link and an owner** | The person at 3 AM knows what to check first |
| **Review noisy alerts every month and delete or fix them** | Alert fatigue makes people ignore real ones |
| **Keep the simple "is it down" alert as a backup** | Covers failures in the SLO tooling itself |
| **Monitor the monitoring** (`up` for Prometheus, the exporters, `blackbox_exporter`) | A silent dashboard looks the same as a healthy one |
| **Route alerts by service ownership** (Alertmanager labels `team`, `severity`) | The right team gets the page |

### 12.7 Review on a schedule

| Cadence | What happens |
|---|---|
| Daily or on each alert | On-call handles it, notes anything odd |
| Weekly | Team looks at budget left, top error causes, open reliability work |
| Monthly | Service review with product: SLO met or missed, incidents, budget policy actions |
| Quarterly | Are the SLOs still right? Too loose (never missed), too tight (always missed), or measuring the wrong thing |
| After every major incident | Blameless postmortem, with action items tracked to done |

An SLO that is always met by a wide margin may be too loose, and teams then spend the extra budget on faster releases. An SLO that is missed every month should be fixed (engineering) or relaxed (agreement), not ignored.

### 12.8 Make it visible

| Item | Contents |
|---|---|
| **Service dashboard** (Grafana) | Current SLI, SLO line, budget remaining, burn rate, last incidents |
| **Status page** | Public or internal. Updated during incidents, with history |
| **Monthly reliability report** | SLI per service, SLO met or not, budget used, incidents, actions |
| **Single owner and docs** | Where the SLO is defined, how it is measured, who to call |

A good dashboard shows the SLO threshold on the same chart as the SLI, so a miss is obvious.

### 12.9 Handle the awkward cases

| Situation | Common approach |
|---|---|
| **Planned maintenance** | Counts against the internal SLO (users still cannot reach the service). Excluded from the SLA only if the contract says so. Announce it in advance and use maintenance windows sparingly |
| **Low traffic** (a few requests a day) | One failure moves the percentage a lot. Use synthetic probes for a steady signal, or longer windows |
| **Partial outages** | Count by error rate, not only by "up or down". A region failing 30% of requests is not "up" |
| **Slow but not failing** | A latency SLI. Users treat very slow as down |
| **Dependency outage you cannot fix** | Still counts against your SLI (users do not care whose fault it is), but note it in the report and use it to justify redundancy |
| **Brand-new service** | Use a draft SLO for the first months, collect data, then commit |
| **Changing the SLO** | Done through the review process, with a written reason, not mid-month to hide a miss |

### 12.10 Tooling teams use

| Need | Examples |
|---|---|
| Metrics | Prometheus, CloudWatch, Datadog |
| Probes | `blackbox_exporter`, Route 53 health checks, CloudWatch Synthetics |
| SLO generation (rules and alerts from a short spec) | Sloth, Pyrra, OpenSLO specs |
| Alert routing | Alertmanager, PagerDuty, Opsgenie |
| Dashboards | Grafana |
| Incident and postmortem tracking | Jira, incident.io, Confluence, a simple git repo |

Generating the rules from a short SLO definition avoids copying the same burn-rate rules by hand and getting the numbers wrong.

### 12.11 A checklist for a new service

- [ ] The user journey is written down.
- [ ] 1 to 3 SLIs are chosen, with "good" and "valid" defined.
- [ ] The measurement source and window are documented.
- [ ] A first SLO is set from measured data, and agreed with product.
- [ ] Dependencies are listed, with their availability, and the chain maths is done.
- [ ] Redundancy is enough for the SLO (a single VM per tier is not enough for 99.9%).
- [ ] An error budget policy exists and is signed off.
- [ ] Burn rate alerts (fast and slow) and a plain "down" alert are in place, each with a runbook.
- [ ] The monitoring itself is monitored.
- [ ] A dashboard shows the SLI, the SLO and the budget left.
- [ ] Review dates are in the calendar (weekly, monthly, quarterly).
- [ ] If there is an SLA: exclusions, credits, claim process and audit evidence are agreed with legal.

### 12.12 What this means for your expense lab

| Company practice | Lab version |
|---|---|
| Documented measurement | Section 5 of this file (the three SLIs) |
| SLO below chain availability | 99.5% SLO. Three single VMs in a chain give about 99.7%, so there is little room |
| Burn rate alerts | Section 7 and section 11 |
| Monitor the monitoring | `blackbox_exporter` job in `prometheus-ec2-sd.yml`, plus `up` for each job |
| Dashboard | A Grafana dashboard is not in the stack yet (the README says there is no Grafana) |
| Error budget policy | Write a short one in your own notes, even for a lab. It is a common interview topic |
| Redundancy | Not in the lab. Mention it as the next step when asked how to get to 99.9% |

### 12.13 Interview answers

- **What do companies check besides the maths?** How the SLI is measured, who owns the SLO, what the error budget policy says, whether alerts are on burn rate, and whether dependencies allow the target.
- **Can you promise 99.9% with three 99.9% services in a chain?** No. The chain is 0.999 cubed, about 99.7%.
- **What do you do when the error budget is gone?** Follow the agreed policy: freeze features and spend time on reliability until it recovers.
- **How do you stop alert fatigue?** Page only on user impact and burn rate, give every alert a runbook, and delete or fix noisy ones in a monthly review.
- **Who writes the SLA?** Business and legal, with engineering input on what can actually be measured and met.
- **Why exclude planned maintenance from the SLA but not the SLO?** The SLA is a commercial promise with agreed exclusions. The SLO reflects what users experience, and they cannot use the service during maintenance either.

---

## References

- Google SRE Book, chapter "Service Level Objectives".
- Google SRE Workbook, chapter "Alerting on SLOs".
- Prometheus docs: recording rules, `promtool check rules`.
- This repo: `docs/service-discovery-and-relabeling.md` (black box probes, section 8 and section 12).
