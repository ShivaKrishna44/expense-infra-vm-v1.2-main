# Observability Interview Q&A

Questions and answers on Prometheus, service discovery, relabeling, exporters, black box monitoring, SLI/SLO/SLA, error budgets, alerting and troubleshooting. Many answers use the `expense` stack from this repo, so you can describe it as a practice project.

Status: written from Prometheus documentation, Google SRE material and this repo's docs. Not run against a live system. Where an answer quotes a default value (retention, intervals), confirm it against the Prometheus version you use.

## How to use this file

- Read the **short answer** first. Say that in an interview, then add detail if asked.
- Questions are grouped by topic and marked **[Basic]**, **[Intermediate]** or **[Advanced]**.
- Section 12 has scenario questions. Practise them aloud, because interviewers use them to test real understanding.
- Details live in the other docs in this folder: `service-discovery-and-relabeling.md`, `sla-sli-slo.md`, `default-vs-custom-metrics.md`.

## Contents

1. [Monitoring fundamentals](#1-monitoring-fundamentals)
2. [Prometheus architecture](#2-prometheus-architecture)
3. [Metric types and PromQL](#3-metric-types-and-promql)
4. [Exporters and scraping](#4-exporters-and-scraping)
5. [Service discovery](#5-service-discovery)
6. [Relabeling and labels](#6-relabeling-and-labels)
7. [White box and black box monitoring](#7-white-box-and-black-box-monitoring)
8. [SLI, SLO, SLA and error budgets](#8-sli-slo-sla-and-error-budgets)
9. [Alerting and Alertmanager](#9-alerting-and-alertmanager)
10. [Default vs custom metrics](#10-default-vs-custom-metrics)
11. [Scale, high availability and storage](#11-scale-high-availability-and-storage)
12. [Scenario and troubleshooting questions](#12-scenario-and-troubleshooting-questions)
13. [Rapid-fire round](#13-rapid-fire-round)
14. [Describing your project honestly](#14-describing-your-project-honestly)
15. [Questions to ask the interviewer](#15-questions-to-ask-the-interviewer)

---

## 1. Monitoring fundamentals

**Q1. [Basic] What is the difference between monitoring and observability?**
Monitoring checks known conditions: "is the disk full, is the site up". Observability is the ability to ask new questions about a system from the data it emits (metrics, logs, traces) when something unexpected happens. Monitoring tells you something is wrong. Observability helps you find why.

**Q2. [Basic] What are the three pillars of observability?**
Metrics (numbers over time), logs (events with detail), and traces (the path of one request across services). Metrics are cheap and good for alerting and trends. Logs and traces explain individual events.

**Q3. [Basic] What are the four golden signals?**
Latency, traffic, errors and saturation. They are the minimum to watch for any user-facing service.

**Q4. [Intermediate] What are RED and USE?**
RED is for services: **R**ate, **E**rrors, **D**uration. USE is for resources such as CPU, memory, disks and connection pools: **U**tilization, **S**aturation, **E**rrors.

**Q5. [Intermediate] What should you alert on, symptoms or causes?**
Symptoms: things users feel, such as error rate, latency, failed probes. Causes (CPU high, memory high) go on dashboards for investigation. Alerting on causes pages people when nothing is wrong, which leads to alert fatigue.

**Q6. [Intermediate] What is alert fatigue and how do you reduce it?**
Too many alerts, many of them not actionable, so people start ignoring them. Reduce it by paging only on user impact, using burn-rate alerts, adding a `for:` duration, giving every alert a runbook and owner, and reviewing and deleting noisy alerts monthly.

---

## 2. Prometheus architecture

**Q7. [Basic] What is Prometheus?**
An open-source monitoring system and time-series database. It **pulls** (scrapes) metrics from HTTP endpoints at a set interval, stores them with labels, lets you query them with PromQL, and evaluates alert rules.

**Q8. [Basic] Why does Prometheus pull instead of push?**
Pulling lets Prometheus know whether a target is up (a failed scrape means down), keeps the central server in control of scrape rate, and makes it easy to test a target with `curl`. Targets only need to expose an endpoint.

**Q9. [Basic] What are the main components?**
The Prometheus server (scraper, storage, rule engine, query API and UI), exporters or instrumented apps that expose metrics, Alertmanager (routes alerts), Pushgateway (for short-lived jobs), and often Grafana for dashboards.

**Q10. [Basic] What is the default port, and the default scrape interval?**
Port 9090. The built-in default `scrape_interval` is 1 minute and `scrape_timeout` is 10 seconds. In this repo's `prometheus-ec2-sd.yml`, `global` sets 15s and 10s.

**Q11. [Basic] What is the default retention?**
15 days. Change it with `--storage.tsdb.retention.time`. A 30-day SLO query needs more than 15 days of data, so you must raise it.

**Q12. [Intermediate] When would you use the Pushgateway?**
For short-lived batch jobs that finish before Prometheus can scrape them. The job pushes its result and Prometheus scrapes the gateway. Do not use it for long-running services: the gateway keeps the last value forever and hides failures.

**Q13. [Intermediate] How do you reload Prometheus config without a restart?**
Send `SIGHUP` (`systemctl reload prometheus`) or call `POST /-/reload` if `--web.enable-lifecycle` is set. Validate first with `promtool check config`. If the new file is invalid, Prometheus keeps the old config.

**Q14. [Intermediate] How does Prometheus store data?**
In a local time-series database (TSDB) made of two-hour blocks, a write-ahead log for recent data, and compaction into larger blocks. It is a single-node store by design.

**Q15. [Intermediate] What is staleness in Prometheus?**
When a target or series disappears, Prometheus writes a staleness marker, so queries stop returning the old value right away. Otherwise an instant query looks back up to 5 minutes for the last sample.

**Q16. [Advanced] What are `external_labels`?**
Labels added to every series when it leaves this Prometheus (federation, remote write, alerts). They identify the source, for example `region` or `cluster`, so data from many Prometheus servers can be told apart.

---

## 3. Metric types and PromQL

**Q17. [Basic] What are the four metric types?**
Counter (only increases, resets on restart), gauge (goes up and down), histogram (counts observations into buckets, plus a sum and a count), summary (quantiles calculated in the app).

**Q18. [Basic] How do you query a counter?**
With `rate()` or `increase()`. The raw value is cumulative and meaningless alone. `rate()` also handles counter resets.

**Q19. [Intermediate] What is the difference between `rate`, `irate` and `increase`?**
`rate(x[5m])` is the per-second average over the window. `irate` uses only the last two samples, so it is spiky and suits fast-moving graphs. `increase(x[1h])` is the total growth over the window (the same as `rate x seconds`).

**Q20. [Intermediate] How do you get the 95th percentile latency?**
```promql
histogram_quantile(0.95, sum by (le) (rate(http_request_duration_seconds_bucket[5m])))
```
You sum the buckets across instances first, then compute the quantile.

**Q21. [Intermediate] Why is averaging percentiles wrong?**
The average of two p95 values is not the p95 of the combined traffic. Histograms can be added bucket by bucket, so you aggregate first and then calculate the quantile. Summaries cannot be aggregated.

**Q22. [Intermediate] What is the difference between `by` and `without`?**
`by (a, b)` keeps only those labels in the result. `without (a, b)` removes those labels and keeps the rest.

**Q23. [Intermediate] What is `absent()` for?**
It returns 1 when a metric has no series, so you can alert on a missing metric, for example `absent(up{job="mysql"})` when a job disappears. A normal alert on `up == 0` cannot fire if the series does not exist.

**Q24. [Intermediate] What does `offset` do?**
It shifts the query back in time: `rate(x[5m] offset 1d)` is the same rate one day ago. It is useful for "today versus yesterday" comparisons.

**Q25. [Advanced] What are `on`, `ignoring`, `group_left` and `group_right`?**
Vector matching controls for binary operations. `on(labels)` matches series only on those labels. `ignoring(labels)` matches on all other labels. `group_left` allows a many-to-one match and copies extra labels from the "one" side, for example adding a `name` label from an info metric to another metric.

**Q26. [Advanced] What are recording rules and why use them?**
Rules that compute an expression on a schedule and store it as a new series, such as `sli:availability:ratio_5m`. They make dashboards and alerts fast, and stabilise expensive queries over long ranges.

**Q27. [Advanced] What is a subquery?**
A range query over an expression, written `expr[7d:15s]`. It lets you apply range functions to something that is not a plain metric. It is expensive over long ranges, so use recording rules for repeated use.

---

## 4. Exporters and scraping

**Q28. [Basic] What is an exporter?**
A small program that reads metrics from a system that does not speak Prometheus, and exposes them in Prometheus format on an HTTP endpoint (usually `/metrics`).

**Q29. [Basic] Name common exporters and their ports.**
`node_exporter` 9100 (host), NGINX exporter 9113, `mysqld_exporter` 9104, `blackbox_exporter` 9115. In this stack the backend exposes its own metrics on 9101.

**Q30. [Basic] What does the `up` metric mean?**
Prometheus creates it for every target. 1 means the scrape worked, 0 means it failed. It says nothing about application health beyond that.

**Q31. [Intermediate] Why can `up` be 1 while the site is down?**
Because `up` reports whether Prometheus could scrape the target. For black box probes, `up == 1` means `blackbox_exporter` answered. Whether the website passed is in `probe_success`.

**Q32. [Intermediate] What does `scrape_timeout` have to satisfy?**
It must be less than or equal to `scrape_interval`. A scrape that takes longer than the timeout fails with `context deadline exceeded`.

**Q33. [Intermediate] What does `honor_labels` do?**
If a target exposes a label that clashes with one Prometheus attaches (such as `job` or `instance`), `honor_labels: false` (default) renames the target's label with an `exported_` prefix. `true` keeps the target's label. It is mostly used for the Pushgateway and federation.

**Q34. [Intermediate] A target shows `connection refused`. What does that mean?**
The network path and firewall allow the connection, but nothing is listening on that port. The exporter service is not running or listens on another port. Check `systemctl status` and `ss -tulpn` on that VM.

**Q35. [Intermediate] A target shows `context deadline exceeded`. What does that mean?**
The connection did not complete in time. Usual causes: the security group does not allow the Prometheus IP, Prometheus uses a private IP from another VPC, or the exporter is too slow for the timeout.

**Q36. [Intermediate] What is the node_exporter textfile collector?**
A way to expose custom metrics from scripts. A script writes a `.prom` file into a directory, and `node_exporter` serves its contents. Write to a temporary file and rename it so a scrape never reads a half-written file.

**Q37. [Advanced] What does `status=217/USER` in `systemctl status` mean?**
systemd could not switch to the user named in the unit, so the user does not exist. Create it with `useradd --system --no-create-home --shell /sbin/nologin <user>`, then fix ownership with `chown -R`.

---

## 5. Service discovery

**Q38. [Basic] What is service discovery in Prometheus?**
Prometheus asks a source of truth (EC2 API, Kubernetes API, DNS, a file, Consul) for its list of targets and refreshes it on a schedule. New targets appear and removed ones disappear without editing the config.

**Q39. [Basic] Why not just use `static_configs`?**
Static targets break when IPs change. Replacing a VM gives it a new private IP, and the static config keeps scraping the old one. Discovery follows the change.

**Q40. [Intermediate] How does Prometheus find EC2 instances?**
With `ec2_sd_configs`: a region, a port, and optional `filters`. It calls the EC2 API (`DescribeInstances`) and returns one target per instance, with `__meta_ec2_*` labels such as the tags, private IP and availability zone.

**Q41. [Intermediate] How does Prometheus authenticate to the EC2 API?**
Through the instance role, with no keys in the config. In this stack the role `expense-prometheus` allows `ec2:DescribeInstances` and `ec2:DescribeAvailabilityZones`.

**Q42. [Intermediate] Why does the `ec2_sd_configs` entry need `port:`?**
Discovery returns instances, not ports. The `port` is added to the private IP. The default is 80, which is almost never right for an exporter.

**Q43. [Intermediate] Why does MySQL appear in two jobs?**
One discovery config gives one port per instance. The MySQL VM runs `node_exporter` on 9100 and `mysqld_exporter` on 9104, so it needs two jobs: `node` and `mysql`.

**Q44. [Intermediate] `filters` or relabel `keep`?**
`filters` run in the EC2 API call and give fewer results, with exact matches only. `keep` runs in Prometheus with a regex and shows dropped targets in the UI. Use `filters` for the broad cut (`Monitoring=true`) and `keep` for finer rules (`Tier=db`).

**Q45. [Intermediate] A VM tagged correctly is missing from the targets. What do you check?**
Whether the `Monitoring` tag is exactly `true` (tag keys and values are case-sensitive), whether the instance is `running`, whether `region` matches, whether the role is attached (look for `UnauthorizedOperation` in `journalctl -u prometheus`), and Status > Service Discovery to see if it was discovered but dropped.

**Q46. [Advanced] How does discovery behave when a VM is replaced?**
The old instance disappears from the EC2 API list and the new one appears on the next refresh (60 seconds by default). Its private IP changes, so a series keyed by `instance="ip:port"` ends and a new one starts. Query by a stable label such as `name` or `instance_id` to follow it.

**Q47. [Advanced] How does Kubernetes discovery differ?**
`kubernetes_sd_configs` with a `role` (pod, service, endpoints, node) reads the Kubernetes API. Labels like `__meta_kubernetes_pod_name` and pod annotations replace EC2 tags. With `kube-prometheus-stack`, you normally create `ServiceMonitor` and `PodMonitor` objects, and the operator turns them into discovery and relabel config.

**Q48. [Advanced] What other discovery types exist?**
File (a JSON or YAML file Prometheus watches), DNS (A, AAAA, SRV), Consul, HTTP (an API returns the list), and cloud providers such as EC2, Azure and GCE.

---

## 6. Relabeling and labels

**Q49. [Basic] What is relabeling?**
A list of rules that edit a target's labels before the scrape. It decides which targets to keep and how to name and label them.

**Q50. [Basic] What happens to labels starting with `__`?**
They are scrape settings or discovery metadata. Prometheus uses them to build the scrape and then discards them. Labels without `__` are stored on every series. `__name__` is the exception: it holds the metric name and is kept.

**Q51. [Basic] How do you keep a value from a `__meta_*` label?**
Copy it into a normal label with a `replace` rule:
```yaml
- source_labels: [__meta_ec2_tag_Tier]
  target_label: tier
```

**Q52. [Intermediate] What is the difference between `relabel_configs` and `metric_relabel_configs`?**
`relabel_configs` runs on the target before the scrape: choose targets, set `job`, `instance`, address and labels. `metric_relabel_configs` runs on each scraped sample before storage: drop or rename metrics and labels. The first sees EC2 tags. The second sees metric names.

**Q53. [Intermediate] Name all the relabeling hooks.**
`relabel_configs`, `metric_relabel_configs`, `alert_relabel_configs` (before alerts reach Alertmanager) and `write_relabel_configs` (under `remote_write`).

**Q54. [Intermediate] What are the relabel actions?**
`replace` (default), `keep`, `drop`, `labelmap`, `labeldrop`, `labelkeep`, `hashmod`, `lowercase`, `uppercase`, `keepequal` and `dropequal`.

**Q55. [Intermediate] Why does my regex not match?**
Relabel regexes are fully anchored: `regex: front` means `^front$` and does not match `frontend`. Use `front.*`.

**Q56. [Intermediate] Which labels build the scrape request?**
`__scheme__`, `__address__`, `__metrics_path__`, `__scrape_interval__`, `__scrape_timeout__` and `__param_<name>`. The URL is `scheme://address metrics_path ?params`.

**Q57. [Intermediate] What labels does Prometheus add automatically?**
`job` (from `job_name`) and `instance` (from the final `__address__`), unless a rule sets them.

**Q58. [Intermediate] What metrics does Prometheus create for every target?**
`up`, `scrape_duration_seconds`, `scrape_samples_scraped`, `scrape_samples_post_metric_relabeling` and `scrape_series_added`.

**Q59. [Intermediate] How do you drop a noisy metric?**
```yaml
metric_relabel_configs:
  - source_labels: [__name__]
    regex: "go_gc.*"
    action: drop
```
Dropped samples are gone for good, so check dashboards and alerts first.

**Q60. [Advanced] What does `hashmod` do?**
It sets a label to the hash of the source labels modulo a number. Used to split targets across several Prometheus servers: each server keeps targets where the hash equals its shard number.

**Q61. [Advanced] What are `__tmp` labels?**
Labels starting with `__tmp` are reserved for temporary use inside relabel rules. Prometheus will not use them itself, so they are safe for holding an intermediate value.

**Q62. [Advanced] Why is the `__address__` rewrite last in a black box job?**
Earlier rules need the original `__address__` (the real target). The rule that points `__address__` at the exporter (`localhost:9115`) must come last, or the real target is lost before it is copied into `__param_target` and `instance`.

**Q63. [Advanced] What is label cardinality and why does it matter?**
The number of unique label combinations. Each is a separate time series. Labels with unbounded values (user IDs, request IDs, raw URLs) can create millions of series and overload Prometheus. Use route templates and bounded values.

---

## 7. White box and black box monitoring

**Q64. [Basic] What is white box monitoring?**
Monitoring that uses the system's internals: CPU, memory, database connections, request counters. It explains why something is slow or broken.

**Q65. [Basic] What is black box monitoring?**
Testing from outside, as a user would, without knowing the internals: is the site up, does DNS resolve, when does the certificate expire, how long does a response take.

**Q66. [Basic] Which one do you use for user impact?**
Black box. It sees failures the internals cannot: DNS, load balancer, certificate, network path.

**Q67. [Intermediate] Do you need both?**
Yes. Black box detects the problem the way a user sees it. White box explains the cause. A probe fails (detection), and MySQL connections at the limit explain it (cause).

**Q68. [Intermediate] How does `blackbox_exporter` work with Prometheus?**
Prometheus scrapes `/probe` on the exporter with `target` and `module` parameters. The exporter performs the real check and returns `probe_*` metrics. Relabeling moves the real target into `__param_target` and rewrites `__address__` to the exporter.

**Q69. [Intermediate] Write the relabel rules for a probe job.**
```yaml
relabel_configs:
  - source_labels: [__address__]
    target_label: __param_target
  - source_labels: [__param_target]
    target_label: instance
  - target_label: __address__
    replacement: localhost:9115
```

**Q70. [Intermediate] Which probe metrics matter most?**
`probe_success` (1 or 0), `probe_duration_seconds`, `probe_http_status_code`, `probe_dns_lookup_time_seconds` and `probe_ssl_earliest_cert_expiry` (a Unix timestamp).

**Q71. [Intermediate] How do you alert on a certificate expiring?**
```promql
(probe_ssl_earliest_cert_expiry - time()) / 86400 < 14
```
That fires when fewer than 14 days remain.

**Q72. [Advanced] How is a DNS probe different?**
The **target** is the DNS server to ask, and the **module** holds the name to look up. For example target `8.8.8.8` with module `dns_expense_a` checks what the public sees. Target `169.254.169.253` (the VPC resolver) checks what the VMs see.

**Q73. [Advanced] Where should `blackbox_exporter` run?**
Ideally outside your infrastructure, since a probe from inside the same VPC can fail together with the thing it watches. A lab can run it on the Prometheus VM. Production often probes from several locations.

---

## 8. SLI, SLO, SLA and error budgets

**Q74. [Basic] Define SLI, SLO and SLA.**
SLI: a measurement of service behavior (99.7% of requests succeeded). SLO: the internal target for it (99.5%). SLA: the customer promise with consequences (99%, with credits if missed).

**Q75. [Basic] Why is the SLO stricter than the SLA?**
To get warning and time to react before the promise is broken and a penalty applies.

**Q76. [Basic] What is an error budget?**
100% minus the SLO. For 99.5%, the budget is 0.5%, which is 216 minutes of downtime in 30 days, or 5 failures in every 1,000 requests.

**Q77. [Basic] How much downtime does 99.9% allow in 30 days?**
43,200 minutes x 0.001 = 43.2 minutes. 99.99% allows 4.32 minutes. 99.5% allows 216 minutes.

**Q78. [Intermediate] What makes a good SLI?**
A ratio of good events to valid events that reflects user experience, such as successful requests over all requests, or probes under one second over all probes. CPU and memory are not good SLIs.

**Q79. [Intermediate] Which monitoring type feeds SLIs?**
Mostly black box probes, or request metrics from the load balancer or the app. White box metrics explain a missed SLO. They are not the SLI itself.

**Q80. [Intermediate] What happens when the error budget runs out?**
The agreed error budget policy applies, typically a feature freeze and reliability work until the budget recovers, unless leadership approves an exception. The policy must be agreed in advance.

**Q81. [Intermediate] Can you promise 99.9% with three services in a chain, each 99.9%?**
No. Chain availability multiplies: 0.999 cubed is about 99.70%, roughly 130 minutes of downtime per month. Redundancy or removing a dependency from the critical path is needed.

**Q82. [Intermediate] What is burn rate?**
Error rate divided by the error budget. Burn rate 1 uses the budget exactly over the SLO window. Burn rate 10 uses it in a tenth of the window.

**Q83. [Intermediate] What is burn time?**
How long until the budget is gone at the current burn rate: SLO window divided by burn rate. At a 5% error rate with a 0.5% budget, burn rate is 10 and 30 days / 10 = 3 days.

**Q84. [Intermediate] Why alert on burn rate instead of the SLO?**
Alerting after the SLO is breached is too late. Burn-rate alerts warn while there is still budget left, and scale the urgency to how fast it is being used.

**Q85. [Intermediate] Why use two windows in a burn-rate alert?**
The long window (for example 1 hour) ignores tiny blips. The short window (5 minutes) confirms the problem is happening now and lets the alert clear soon after the fix. Both must be over the threshold.

**Q86. [Intermediate] Give the standard burn-rate alert levels for a 30-day SLO.**
Burn rate 14.4 over 1 hour with 5 minutes (about 2% of the budget, page now). Burn rate 6 over 6 hours with 30 minutes (5%, page). Burn rate 1 over 3 days with 6 hours (10%, ticket).

**Q87. [Advanced] For SLO 99.5%, what error rate triggers the urgent alert?**
14.4 x 0.005 = 7.2% over both the 1-hour and 5-minute windows. A full outage crosses it in about 4.3 minutes (60 x 0.072), plus the `for:` wait.

**Q88. [Advanced] A 3-minute full outage happens once. Does the urgent alert fire?**
No. The 5-minute window shows 60%, but the 1-hour window shows 3/60 = 5%, under 7.2%. It cost 3/216, about 1.4%, of the monthly budget.

**Q89. [Advanced] Should planned maintenance count against the SLO?**
Usually yes for the internal SLO, since users cannot use the service. The SLA often excludes it, if the contract says so.

**Q90. [Advanced] How do you handle low traffic services?**
One failure moves the percentage a lot. Use synthetic probes for a steady signal, use longer windows, or define the SLO on probes.

**Q91. [Advanced] What does the Prometheus retention have to do with SLOs?**
A 30-day SLO query needs 30 days of data. The default retention is 15 days, so raise it or use a shorter window, or store long-term data in remote storage.

---

## 9. Alerting and Alertmanager

**Q92. [Basic] What does an alert rule look like?**
```yaml
- alert: SiteDown
  expr: probe_success{job="blackbox_http"} == 0
  for: 2m
  labels:
    severity: critical
  annotations:
    summary: "{{ $labels.instance }} is not answering probes"
```

**Q93. [Basic] What does `for:` do?**
The condition must stay true for that long. During the wait the alert is **pending**, after it the alert is **firing**. It stops single failed probes from paging.

**Q94. [Intermediate] What does Alertmanager do?**
It receives firing alerts from Prometheus, then deduplicates, groups, routes and silences them, and sends notifications to receivers (Slack, email, PagerDuty).

**Q95. [Intermediate] Explain grouping, inhibition and silences.**
Grouping combines related alerts into one notification. Inhibition suppresses alerts that follow from a bigger one (a host-down alert hides the service alerts on that host). Silences mute matching alerts for a set time, for example during maintenance.

**Q96. [Intermediate] How do routes work?**
A tree of matchers on alert labels (`team`, `severity`) decides which receiver gets which alert. Good labels on alerts are what make routing possible.

**Q97. [Intermediate] Does Prometheus send notifications?**
No. It only evaluates rules and sends alerts to Alertmanager. Alertmanager sends the notifications.

**Q98. [Advanced] How do you make Alertmanager highly available?**
Run several instances in a gossip cluster, and point every Prometheus at all of them. Alertmanager deduplicates, so duplicate notifications are not sent.

**Q99. [Advanced] What is a dead man's switch alert?**
An alert that always fires (`vector(1)`) and goes to an external service. If the notifications stop arriving, the external service alerts you, so you know the alerting pipeline itself is broken.

**Q100. [Advanced] What do you put on every alert?**
A severity, an owner or team label, a clear summary, and a runbook link. The on-call person must know what to check first.

---

## 10. Default vs custom metrics

**Q101. [Basic] What is the difference between default and custom metrics?**
Default metrics come from a ready-made exporter or library and describe machines, processes and engines. Custom metrics are defined in your own code or scripts and describe your application and business.

**Q102. [Basic] Give examples of each.**
Default: `node_cpu_seconds_total`, `mysql_up`, `nginx_up`. Custom: `expenses_created_total`, request latency per route, queue length.

**Q103. [Intermediate] When do you add custom metrics?**
When a question about users or the business cannot be answered by existing exporters: errors and latency per route, business events, dependency timing. Start with defaults and add custom metrics for specific gaps.

**Q104. [Intermediate] Can all metrics be created without code changes?**
Not all. For software you cannot change: use an existing exporter, the textfile collector, a SQL-style exporter, or Pushgateway for batch jobs. For application behavior, instrumenting the code is the right approach.

**Q105. [Intermediate] Does Prometheus treat custom metrics differently?**
No. It scrapes any endpoint the same way. The only difference is who wrote the code that exposes them.

**Q106. [Intermediate] Which labels are safe on a custom metric?**
Low-cardinality ones: `method`, `route` (as a template), `status`. Never user IDs, session IDs or raw URLs.

**Q107. [Intermediate] Naming rules?**
`snake_case`, a prefix for the app, base units in the name (`_seconds`, `_bytes`), counters ending in `_total`, and a useful `help` text.

**Q108. [Advanced] Default metrics are all green but users complain about wrong data. Why?**
Defaults measure the system, not the correctness of results. A bug that returns wrong totals leaves CPU, memory and uptime normal. Only business or correctness metrics, or a user-level check, can show it.

**Q109. [Advanced] How would you add request latency per endpoint to a Node.js backend?**
Use a client library such as `prom-client`: a histogram `http_request_duration_seconds` with `method` and `route` labels, recorded in middleware, exposed on the metrics port (9101 here). Then `histogram_quantile` gives percentiles.

---

## 11. Scale, high availability and storage

**Q110. [Intermediate] How do you make Prometheus highly available?**
Run two identical servers scraping the same targets. Both store data. Alertmanager deduplicates alerts. Queries go to either. This protects against one server failing. The two servers can still hold slightly different data (for example after one was down), so it is not a long-term storage answer.

**Q111. [Intermediate] What is federation?**
One Prometheus scrapes selected series from another's `/federate` endpoint. Used to build a global view of aggregated metrics from per-cluster servers.

**Q112. [Intermediate] What is `remote_write`?**
Sending samples from Prometheus to a remote storage system. Used for long-term retention, a global view, or an off-site backup.

**Q113. [Advanced] How do you keep metrics for a year?**
Prometheus local storage is not meant for that. Use `remote_write` to a long-term store such as Thanos, Cortex, Mimir or VictoriaMetrics, or Thanos sidecars that upload blocks to object storage (S3).

**Q114. [Advanced] What are Thanos and Mimir at a high level?**
Systems that add global query, long-term storage and downsampling on top of Prometheus. Thanos uploads Prometheus blocks to object storage and queries across servers. Mimir and Cortex receive data by remote write into a horizontally scalable store.

**Q115. [Advanced] How do you scale scraping when one server is not enough?**
Shard targets across servers with `hashmod` relabeling, or split by team or cluster, then combine with federation or a global query layer. Also cut cardinality and scrape intervals.

**Q116. [Advanced] What makes a Prometheus server heavy?**
Number of active series (cardinality), scrape interval, retention, and expensive queries. Memory grows with series count.

**Q117. [Advanced] How do you find the metrics that use the most series?**
```promql
topk(10, count by (__name__) ({__name__=~".+"}))
```
It is a heavy query, so run it rarely. The TSDB status page in the UI also shows top series.

---

## 12. Scenario and troubleshooting questions

Answer these in the order: **what do I check first, what does it tell me, what do I do next**.

**S1. [Intermediate] The SLO burn-rate alert fires. How do you investigate?**
Work from the user's side inward.
1. Confirm user impact: `probe_success{probe="alb"}`.
2. Rule out DNS and the certificate (`blackbox_dns`, `probe_ssl_earliest_cert_expiry`).
3. Check the edge (load balancer 5xx and target health).
4. Check nginx (`nginx_up`, `up{job="nginx"}`).
5. Check the backend (`up`, error ratio, which route).
6. Check MySQL (`mysql_up`, connections against the maximum, slow queries).
7. Check the host for that VM (CPU, memory, disk).
8. Check whether a recent deploy changed anything (`expense_backend_build_info`).
Then fix, and confirm that the probe is back to 1 and the burn rate is falling.

**S2. [Intermediate] A target shows DOWN. What do you do?**
Read the error on the Targets page. `connection refused`: the exporter is not running on that port, so SSH in and check `systemctl status` and `ss -tulpn`. `context deadline exceeded`: firewall or wrong IP, so check the security group and whether you used a private IP across VPCs. `server returned HTTP 404`: wrong `metrics_path`. Then test with `curl` from the Prometheus VM.

**S3. [Intermediate] Prometheus will not start after you edit the config. What do you do?**
Run `promtool check config /etc/prometheus/prometheus.yml` to see the exact line. Check the file extension (`.yml`, not `.yaml`, if the unit expects `.yml`), unsupported fields, and `journalctl -u prometheus -n 50`. Check file ownership.

**S4. [Intermediate] You replaced the backend VM with Terraform. What happens in Prometheus?**
EC2 discovery drops the old instance and finds the new one within about a minute, with no config edit. The IP changes, so the `instance` label changes. Counters on the new VM start from 0, which `rate()` treats as a reset. Query by `name` or `instance_id` to keep continuity.

**S5. [Intermediate] You replaced the monitoring VM. What did you lose?**
A replaced monitoring VM starts from the default config again, so your scrape jobs and rules are gone, and the stored data is lost with the volume. Keep `prometheus.yml` and rule files in git, and consider remote storage for data.

**S6. [Intermediate] The Service Discovery page shows nothing. Why?**
Wrong `region`, no instance matches the `filters`, the instance profile is missing (`UnauthorizedOperation` in the log), or a tag value has the wrong case.

**S7. [Intermediate] Targets are discovered but all dropped. Why?**
A `keep` or `drop` regex does not match. Remember it is anchored. Compare the label value shown on the Service Discovery page with your regex.

**S8. [Intermediate] `probe_success` is 0 but the site opens in your browser. Why?**
The probe has a different view: it may run in the VPC and use a different DNS resolver, the module may be wrong or missing (check the probe URL with `curl "http://localhost:9115/probe?target=...&module=..."`), the timeout may be too short, TLS validation may fail, or the exporter sees a redirect you did not expect.

**S9. [Intermediate] MySQL connections are at 100%. What next?**
Check `threads_connected` against `max_connections`, find which clients hold connections, and look at the backend for a connection leak or a missing pool limit. Short-term, raise the limit or restart the leaking service. Long-term, set a pool size and timeout, and add a warning alert at 80%.

**S10. [Intermediate] The disk on the database VM is filling. What is your approach?**
Use `node_filesystem_avail_bytes` with `predict_linear` to estimate when it fills, find what grows (binary logs, data, logs), clean or expand the volume, and add an alert that fires on the prediction, not only at 90%.
```promql
predict_linear(node_filesystem_avail_bytes{fstype!~"tmpfs|overlay"}[6h], 24*3600) < 0
```

**S11. [Advanced] You are getting 50 alerts at 3 AM. What do you do?**
Find the root alert, acknowledge, and use inhibition and grouping so a host-down alert hides its service alerts. Afterwards, review which alerts were not actionable and delete or fix them, and move to burn-rate alerts on symptoms.

**S12. [Advanced] A dashboard is slow. Why and how do you fix it?**
Probably an expensive query over a long range or many series. Use recording rules, reduce the range or step, drop unused labels, and check cardinality.

**S13. [Advanced] A metric suddenly stopped appearing. How do you find out why?**
Check whether the target is up, whether the exporter still exposes it (`curl`), whether a `metric_relabel_configs` rule drops it, and whether a label change created a new series. Use `absent()` to alert on missing metrics next time.

**S14. [Advanced] A team asks for 99.99% availability for the expense app. What do you say?**
Show the numbers: 99.99% allows 4.32 minutes per month. With one VM per tier in a chain (about 99.7%), that is not possible. It needs redundancy, multi-AZ, automated failover and faster detection, and it costs more. Ask what users actually need and propose a tiered target.

**S15. [Advanced] How would you design monitoring for a new microservice?**
Defaults first: host exporter, standard exporter, black box probe. Define a user journey and an SLO from the probe. Add custom RED metrics (rate, errors, duration per route) and one or two business counters. Add burn-rate alerts with runbooks, a dashboard showing the SLI, the SLO and the budget left, and a review cadence.

**S16. [Advanced] How would you move this stack from VMs to Kubernetes?**
Replace EC2 discovery with Kubernetes discovery (`ServiceMonitor` and `PodMonitor` via `kube-prometheus-stack`), keep the same exporters as sidecars or DaemonSets (`node_exporter`, `kube-state-metrics`, cAdvisor), and keep the same SLIs, SLOs and alert rules. Labels such as `tier` map to pod labels.

---

## 13. Rapid-fire round

| Question | Answer |
|---|---|
| Default Prometheus port? | 9090 |
| `node_exporter` port? | 9100 |
| Default retention? | 15 days |
| Default scrape interval and timeout? | 1m and 10s |
| Which metric means "target reachable"? | `up` |
| Which metric means "probe passed"? | `probe_success` |
| Counter or gauge: requests total? | Counter |
| Function for per-second counter rate? | `rate()` |
| Function for percentiles from histograms? | `histogram_quantile()` |
| Which relabel hook sees EC2 tags? | `relabel_configs` |
| Which hook sees metric names? | `metric_relabel_configs` |
| Does a `__meta_*` label survive to storage? | No, copy it to a normal label |
| Is the relabel regex anchored? | Yes |
| What stores the SLO window data? | The TSDB, so retention must cover it |
| Allowed downtime at 99.9% for 30 days? | 43.2 minutes |
| Error budget at 99.5%? | 0.5%, 216 minutes, 5 per 1,000 |
| Burn rate for the urgent 1-hour page? | 14.4 |
| Threshold at SLO 99.5% for that alert? | 7.2% error rate |
| Chain of three 99.9% services? | About 99.70% |
| Who sends notifications? | Alertmanager |
| Who evaluates alert rules? | Prometheus |
| Tool for one-off batch job metrics? | Pushgateway |
| Tool for custom metrics from scripts? | `node_exporter` textfile collector |
| What does `for: 2m` do? | The condition must hold 2 minutes before firing |
| White box or black box for user impact? | Black box |
| What is cardinality? | Number of unique label combinations, each a time series |

---

## 14. Describing your project honestly

This repo is a practice project. Say so, and describe what you built and understood. Interviewers trust honest, specific answers more than inflated ones.

A short description you can adapt:

> "I built a lab for monitoring a 3-tier app on AWS. Terraform creates the VPC, an ALB, and four EC2 VMs: frontend, backend, MySQL and a Prometheus VM. Each VM runs `node_exporter`, and the tiers have nginx, MySQL and backend exporters. I used EC2 service discovery with tags, so Prometheus finds VMs without static IPs, and relabeling to keep only the right tier per job and copy tags into labels. I added black box probes for HTTPS, the HTTP-to-HTTPS redirect and DNS. From the probes I defined an availability SLI and a 99.5% SLO, calculated the error budget, and wrote burn-rate alerts with a long and a short window. The lab has no Alertmanager or Grafana yet, so the next step would be adding them."

Points that make it credible:
- Name **one problem you hit and fixed** (for example, a target `connection refused`, or a relabel regex that did not match because it is anchored).
- Know the **numbers** you chose and why (99.5% gives 216 minutes).
- Say what is **missing** and what you would add (Alertmanager, Grafana, redundancy, long-term storage).
- Do not claim production experience you do not have.

---

## 15. Questions to ask the interviewer

- What are the SLOs for your main services, and who owns them?
- How do you decide when to stop releasing features because of the error budget?
- How do you keep alert noise down, and what does on-call look like?
- Do you run Prometheus yourselves, or a managed service (for example Amazon Managed Service for Prometheus, Grafana Cloud)?
- How do you handle long-term metric storage and high availability?
- Which part of observability do you feel is weakest today?

---

## Study order

1. Sections 1 and 2 (an hour): basics and architecture.
2. Sections 3 and 4 (an hour): PromQL and exporters. Run the queries in a real Prometheus.
3. Sections 5 and 6 (an hour): discovery and relabeling. Do the labs in `service-discovery-and-relabeling.md`.
4. Sections 7 and 8 (an hour): black box and SLOs. Do the labs in `sla-sli-slo.md`.
5. Sections 9 to 11, then the scenarios in section 12, aloud.
6. Section 13, a day before the interview.

## References

- Prometheus documentation: Overview, Configuration, Querying, Alerting, Best practices.
- Google SRE Book and SRE Workbook: "Service Level Objectives", "Alerting on SLOs".
- This repo: `docs/service-discovery-and-relabeling.md`, `docs/sla-sli-slo.md`, `docs/default-vs-custom-metrics.md`.
