# Default Metrics, Custom Metrics and the End-to-End Flow

What an exporter gives you for free, what you have to build yourself, how to decide between them, and how one user request travels through the `expense` stack while Prometheus watches every hop.

Status: written from Prometheus and exporter documentation plus this stack's README. Metric names marked "example" are placeholders. The README confirms only `node_load1`, `mysql_up`, `nginx_up`, `expense_backend_build_info` and Prometheus `/-/ready`. Check every other name in the Prometheus UI (type the first letters in the query box) before you use it in a dashboard or alert.

## Contents

1. [The two kinds of metrics](#1-the-two-kinds-of-metrics)
2. [Default metrics in this stack](#2-default-metrics-in-this-stack)
3. [Custom metrics](#3-custom-metrics)
4. [When to use which](#4-when-to-use-which)
5. [How to decide what to measure](#5-how-to-decide-what-to-measure)
6. [End-to-end flow of one request](#6-end-to-end-flow-of-one-request)
7. [End-to-end flow inside Prometheus](#7-end-to-end-flow-inside-prometheus)
8. [Following a problem through the layers](#8-following-a-problem-through-the-layers)
9. [Naming and label rules](#9-naming-and-label-rules)
10. [Hands-on labs](#10-hands-on-labs)
11. [Common mistakes](#11-common-mistakes)
12. [Interview cheat sheet](#12-interview-cheat-sheet)

---

## 1. The two kinds of metrics

| | Default metrics | Custom metrics |
|---|---|---|
| Definition | Metrics that a ready-made exporter or library exposes without you writing any code | Metrics you define yourself for something only you know about |
| Who writes the code | Someone else (Prometheus community, the database vendor) | You or your developers |
| Effort | Install, start, scrape | Code change, test, deploy, document |
| Tells you about | The machine, the process, the database engine, the web server | What your application does for users and for the business |
| Example question | Is the disk full? Is MySQL up? | How many expenses were created in the last hour? How slow is `POST /api/expense`? |
| Example name | `node_cpu_seconds_total`, `mysql_up` | `expenses_created_total` (example), `http_request_duration_seconds` (example) |

Rule of thumb:
- **Default metrics tell you the system is healthy.** They explain *why* something is slow or broken.
- **Custom metrics tell you the product is working.** They show what users and the business actually experience.

You need both. A server can have 5% CPU while the app returns errors, and an app can be fast while the disk fills up.

---

## 2. Default metrics in this stack

Everything below is installed by the Terraform userdata. No application code is involved.

| Source | Port | VM | What it covers |
|---|---|---|---|
| `node_exporter` | 9100 | all 4 | CPU, memory, disk, network, load |
| `mysqld_exporter` | 9104 | mysql | MySQL engine: connections, queries, status |
| NGINX Prometheus exporter | 9113 | frontend | nginx connections and requests (read from `stub_status`) |
| `blackbox_exporter` | 9115 | monitoring | Probes from outside: HTTP, DNS, certificate |
| Prometheus itself | 9090 | monitoring | Its own health, plus the metrics it creates for every target |

### 2.1 Metrics Prometheus creates for every target

These need no exporter. See `service-discovery-and-relabeling.md`, section 13.

| Metric | Meaning |
|---|---|
| `up` | 1 if the scrape worked, 0 if not |
| `scrape_duration_seconds` | How long the scrape took |
| `scrape_samples_scraped` | Samples returned |

### 2.2 Host metrics (`node_exporter`)

| What | Typical metric (check in your UI) | Question it answers |
|---|---|---|
| CPU | `node_cpu_seconds_total` | Is the machine busy? |
| Load | `node_load1` | Are processes queueing for CPU? (named in the README) |
| Memory | `node_memory_MemAvailable_bytes`, `node_memory_MemTotal_bytes` | Are we running out of RAM? |
| Disk space | `node_filesystem_avail_bytes`, `node_filesystem_size_bytes` | Will the disk fill up? |
| Disk I/O | `node_disk_io_time_seconds_total` | Is the disk the bottleneck? |
| Network | `node_network_receive_bytes_total`, `node_network_transmit_bytes_total` | How much traffic? |

Queries:

```promql
# CPU used %, per VM
100 - (avg by (name) (rate(node_cpu_seconds_total{mode="idle"}[5m])) * 100)

# Memory used %
(1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes) * 100

# Disk used % (ignore temporary filesystems)
(1 - node_filesystem_avail_bytes{fstype!~"tmpfs|overlay"} / node_filesystem_size_bytes{fstype!~"tmpfs|overlay"}) * 100
```

### 2.3 Database metrics (`mysqld_exporter`)

| What | Typical metric | Question |
|---|---|---|
| Is the exporter able to log in? | `mysql_up` (named in the README: must be 1) | Is MySQL reachable? |
| Connections | `mysql_global_status_threads_connected`, `mysql_global_variables_max_connections` | Are we near the connection limit? |
| Activity | `mysql_global_status_threads_running`, `mysql_global_status_questions` | How busy is the database? |
| Slow queries | `mysql_global_status_slow_queries` | Are queries getting slow? |

```promql
# Connection usage %
100 * mysql_global_status_threads_connected / mysql_global_variables_max_connections

# Queries per second
rate(mysql_global_status_questions[5m])
```

### 2.4 Web server metrics (NGINX exporter)

| What | Typical metric | Question |
|---|---|---|
| Is nginx answering? | `nginx_up` (named in the README: must be 1) | Is the web server alive? |
| Requests | `nginx_http_requests_total` | How much traffic? |
| Connections | `nginx_connections_active` | How many open connections? |

`stub_status` has no status codes or per-URL data, so nginx default metrics cannot tell you the error rate or the slow pages. Those need custom metrics or an ALB or log-based source.

```promql
rate(nginx_http_requests_total[5m])
```

### 2.5 Outside-in metrics (`blackbox_exporter`)

| Metric | Question |
|---|---|
| `probe_success` | Does the site work for a user right now? |
| `probe_duration_seconds` | How long does a full request take? |
| `probe_ssl_earliest_cert_expiry` | When does the certificate expire? |
| `probe_dns_lookup_time_seconds` | Does DNS resolve and how fast? |

Black box probes are default metrics too, since you write no code. They are the main source for SLIs (see `sla-sli-slo.md`).

### 2.6 Application runtime metrics

Many client libraries add process metrics automatically when you turn them on, for example CPU time, memory and, for Node.js, event loop lag and heap size. These are **default** metrics from the library, not metrics about your business. The stack's README confirms the backend exposes metrics on port 9101 and that `expense_backend_build_info` is present, which means the app already contains some instrumentation. I have not read the backend repository, so open `http://<backend private ip>:9101/metrics` and see exactly what it returns.

### 2.7 What default metrics cannot tell you

| Gap | Why |
|---|---|
| Error rate per API route | The exporters do not see inside HTTP requests to your backend |
| Latency of `POST /api/expense` | Same reason |
| How many expenses users created | That is business logic |
| Failed logins, queue sizes, cache hits | Only your code knows |
| Time spent in one slow dependency call | Only the app measures that call |

Those gaps are what custom metrics fill.

---

## 3. Custom metrics

A custom metric is one you define in code (or in a script) for something specific to your system.

### 3.1 The four metric types

| Type | Behavior | Use for | How to query |
|---|---|---|---|
| **Counter** | Only goes up (resets to 0 on restart) | Requests, errors, items processed | `rate()` or `increase()` |
| **Gauge** | Goes up and down | Queue size, temperature, active sessions | Use directly, or `avg_over_time` |
| **Histogram** | Counts observations into buckets (durations, sizes) | Latency, response size | `histogram_quantile()` |
| **Summary** | Calculates quantiles inside the app | Rare. Histograms are preferred because they can be combined across instances | Read the quantile directly |

### 3.2 What to put in a custom metric

| Category | Example (names are examples) | Type |
|---|---|---|
| Traffic | `http_requests_total{method, route, status}` | Counter |
| Latency | `http_request_duration_seconds{route}` | Histogram |
| Business events | `expenses_created_total`, `logins_failed_total` | Counter |
| Dependency calls | `db_query_duration_seconds{query}` | Histogram |
| Saturation | `db_pool_connections_in_use`, `job_queue_length` | Gauge |
| Build and config | `expense_backend_build_info{version, ref}` (this one exists) | Gauge set to 1 |

### 3.3 Example: instrumenting a Node.js backend

This is an **illustration** of the usual pattern with the `prom-client` library. The real backend code was not read, so adapt it to what the app already does.

```js
const client = require('prom-client');
const http = require('http');

// Default runtime metrics (CPU, memory, event loop, heap)
client.collectDefaultMetrics();

// Custom: traffic and errors
const requests = new client.Counter({
  name: 'http_requests_total',
  help: 'HTTP requests handled',
  labelNames: ['method', 'route', 'status'],
});

// Custom: latency
const duration = new client.Histogram({
  name: 'http_request_duration_seconds',
  help: 'HTTP request duration in seconds',
  labelNames: ['method', 'route'],
  buckets: [0.05, 0.1, 0.25, 0.5, 1, 2.5, 5],
});

// Custom: business event
const expensesCreated = new client.Counter({
  name: 'expenses_created_total',
  help: 'Expenses created by users',
});

// Express-style middleware
app.use((req, res, next) => {
  const end = duration.startTimer();
  res.on('finish', () => {
    const route = req.route ? req.route.path : 'unmatched';   // template, never the raw URL
    requests.inc({ method: req.method, route, status: res.statusCode });
    end({ method: req.method, route });
  });
  next();
});

// In the handler that creates an expense:
//   expensesCreated.inc();

// Separate metrics port (the stack uses 9101)
http.createServer(async (req, res) => {
  if (req.url === '/metrics') {
    res.setHeader('Content-Type', client.register.contentType);
    res.end(await client.register.metrics());
  } else {
    res.statusCode = 404;
    res.end();
  }
}).listen(9101);
```

Queries you get from it:

```promql
# Request rate per route
sum by (route) (rate(http_requests_total{job="backend"}[5m]))

# Error ratio (5xx share)
sum(rate(http_requests_total{job="backend", status=~"5.."}[5m]))
/
sum(rate(http_requests_total{job="backend"}[5m]))

# 95th percentile latency
histogram_quantile(0.95, sum by (le) (rate(http_request_duration_seconds_bucket{job="backend"}[5m])))

# Business view: expenses created per hour
increase(expenses_created_total{job="backend"}[1h])
```

These are the queries the request-based SLI in `sla-sli-slo.md`, section 6.3 refers to.

### 3.4 Custom metrics when you cannot change the code

| Situation | Option |
|---|---|
| Third-party software with no exporter | Search for an existing exporter first |
| A value you can compute with a script (backup age, number of files, a cron result) | `node_exporter` **textfile collector**: a script writes a `.prom` file and `node_exporter` serves it |
| A query result from a database | A separate SQL-style exporter that runs your queries |
| Short-lived batch jobs that end before a scrape | **Pushgateway**: the job pushes its result and Prometheus scrapes the gateway |
| A metric derived from existing ones | A **recording rule** (for example `sli:availability:ratio_5m`) |
| A check from outside | A `blackbox_exporter` module |

The textfile collector is the easiest custom metric to try. Lab 4 uses it. Pushgateway is not part of this stack.

---

## 4. When to use which

### 4.1 Decision flow

```
Need to know something new?
  |
  +-- Is it about a machine, process, database engine or web server?
  |       --> default exporter (check it already exposes it)
  |
  +-- Is it about what users or the business do?
  |       --> custom metric in the application code
  |
  +-- Do you not own the code?
  |       --> look for an existing exporter
  |           --> else textfile collector or a SQL-style exporter
  |
  +-- Is it a short batch job?
  |       --> Pushgateway
  |
  +-- Can it be computed from metrics you already have?
          --> recording rule, no new instrumentation
```

### 4.2 Comparison by situation

| Situation | Use | Reason |
|---|---|---|
| New VM added to the fleet | Default (`node_exporter`) | Standard, no work |
| Check that MySQL is alive | Default (`mysql_up`) | Already there |
| Alert on a full disk | Default | Standard metric |
| Does the site work for users? | Default black box (`probe_success`) | No code, outside view |
| Error rate per API route | **Custom** | Exporters cannot see it |
| Latency of one endpoint | **Custom** (histogram) | Only the app can time it |
| "Orders per minute dropped to 0" | **Custom** (business counter) | Technical metrics stay green while the business stops |
| Time spent in one database call | **Custom** | Only the app knows |
| Backup finished last night? | **Custom** via textfile | A script knows the result |
| Capacity planning | Default (CPU, memory, disk trends) | Built for it |

### 4.3 Order of work for a new service

1. **Defaults first.** Install `node_exporter`, add the service's standard exporter, add a black box probe. This gives you "is it up, is it healthy" in an hour.
2. **Add an SLO** from the probe (see `sla-sli-slo.md`).
3. **Add custom metrics for gaps.** Request rate, errors, latency per route, and one or two business counters.
4. **Add custom metrics only when a question needs them.** Every metric costs storage, query time and maintenance.

---

## 5. How to decide what to measure

### 5.1 Three questions

| Question | Metric type that answers it | Alert style |
|---|---|---|
| **Are users hurt right now?** | Symptoms: error rate, latency, probe success | Page |
| **Why are they hurt?** | Causes: CPU, memory, connections, queue length | Dashboard, no page |
| **Will they be hurt soon?** | Saturation and trends: disk filling, connections near limit, certificate expiry | Ticket or warning |

Alert on **symptoms**. Use causes to investigate. Pages for "CPU is 90%" with no user impact wear out the on-call person.

### 5.2 Two checklists

**RED** for services that handle requests (frontend, backend):

| Letter | Meaning | Source in this stack |
|---|---|---|
| **R**ate | Requests per second | `nginx_http_requests_total` (default), `http_requests_total` (custom) |
| **E**rrors | Share that fail | custom `http_requests_total{status=~"5.."}`, black box `probe_success` |
| **D**uration | How long they take | custom `http_request_duration_seconds`, black box `probe_duration_seconds` |

**USE** for resources (CPU, memory, disk, database connections):

| Letter | Meaning | Example |
|---|---|---|
| **U**tilization | Percent busy | CPU %, memory %, disk % |
| **S**aturation | Work waiting | `node_load1`, connection usage vs max |
| **E**rrors | Failures | Disk errors, aborted MySQL connections |

The "four golden signals" from Google SRE are latency, traffic, errors and saturation. They combine RED and USE.

### 5.3 Per-tier plan for the expense stack

| Tier | Defaults | Custom (add when needed) |
|---|---|---|
| ALB / edge | Black box HTTPS and redirect probes, certificate expiry | ALB request and 5xx counts (from CloudWatch) |
| Frontend (nginx) | `nginx_up`, `nginx_http_requests_total`, `nginx_connections_active`, `node_*` | Per-route and status metrics from nginx logs (optional) |
| Backend (Node.js) | Runtime metrics, `expense_backend_build_info`, `node_*` | Request counter, latency histogram, `expenses_created_total`, DB call timing |
| MySQL | `mysql_up`, connections, questions, `node_*` | Slow query counts per query, table sizes (SQL exporter) |
| Whole system | `up`, `probe_success`, SLI recording rules | Business KPIs, backup age (textfile) |

### 5.4 Ask before you add a metric

| Question | If the answer is no |
|---|---|
| Will someone look at it or alert on it? | Do not add it |
| Does it have a clear owner and meaning? | Write the meaning in `help` text |
| Are the labels low-cardinality? | Remove or bucket the labels (section 9) |
| Does an existing metric already answer this? | Reuse it |

---

## 6. End-to-end flow of one request

One user adds an expense. Here is the path, and which metrics change at each hop.

```
 User browser
     |  (1) DNS lookup: expense.<domain>
     v
 Route53  ----------------------------------------> black box: blackbox_dns, probe_dns_*
     |  (2) HTTPS:443
     v
 ALB (TLS ends here, ACM certificate) ------------> black box: probe_ssl_*, probe_http_*
     |  (3) HTTP:80, forwarded to the frontend
     v
 Frontend VM: nginx ------------------------------> nginx_up, nginx_http_requests_total   (default, :9113)
     |                                              node_*                                  (default, :9100)
     |  (4) /api/... proxied to backend.<domain>:8080
     v
 Backend VM: Node.js API -------------------------> runtime + expense_backend_build_info    (default, :9101)
     |                                              http_requests_total, duration, expenses_created_total  (custom, :9101)
     |                                              node_*                                  (default, :9100)
     |  (5) SQL to mysql.<domain>:3306
     v
 MySQL VM ----------------------------------------> mysql_up, connections, questions       (default, :9104)
                                                    node_*                                  (default, :9100)
     |
     |  (6) result goes back up the same path: MySQL -> backend -> nginx -> ALB -> user
     v
 User sees the new expense in the list
```

### 6.1 Step by step

| Step | What happens | Metrics that move | Default or custom |
|---|---|---|---|
| 1 | Browser resolves the name | `probe_dns_lookup_time_seconds` (from probes, not from this one user) | Default (black box) |
| 2 | TLS handshake with the ALB | `probe_ssl_earliest_cert_expiry`, `probe_http_duration_seconds` (probe view) | Default |
| 3 | ALB forwards to the frontend | ALB metrics in CloudWatch (not collected by this stack yet) | Default, other source |
| 4 | nginx receives the request and proxies `/api` | `nginx_http_requests_total` rises, `nginx_connections_active` changes | Default |
| 5 | Backend handles the request | `http_requests_total{route="/api/expense", status="201"}` rises, the duration histogram records the time, `expenses_created_total` rises | **Custom** |
| 6 | Backend queries MySQL | `mysql_global_status_questions` rises, `threads_connected` may change | Default |
| 7 | Response returns | The same counters record the status | Mixed |
| Always | Every VM runs the same host exporter | `node_cpu_seconds_total`, memory, disk, network | Default |

Note what **only custom metrics** show: that the request was `POST /api/expense`, that it returned 201 and not 500, how long it took, and that an expense was created. The default metrics only show that "some traffic passed" and "the machine is fine".

### 6.2 What a user feels versus what each layer sees

| Failure | User sees | Default metrics show | Custom metrics show |
|---|---|---|---|
| MySQL stopped | Errors on every page | `mysql_up == 0` | Backend 5xx rate rises, DB call errors |
| Backend crashed | 502 | `up{job="backend"} == 0`, `probe_success == 0` | Nothing (the app is gone) |
| nginx stopped | Site unreachable | `nginx_up == 0`, `probe_success == 0` | Nothing |
| Slow SQL query | Page takes 8 seconds | Maybe MySQL slow query counter | Latency histogram for that route climbs |
| Bug returns wrong data | Wrong totals shown | **Nothing is red** | Only a business or correctness metric could show it |
| Certificate expired | Browser warning | `probe_ssl_earliest_cert_expiry` near now | Nothing |
| Disk full on MySQL VM | Writes fail | Disk % at 100, MySQL errors | Backend errors on writes |

The row "bug returns wrong data" shows why default metrics are not enough.

---

## 7. End-to-end flow inside Prometheus

How a number goes from an exporter to a person being alerted. This repeats the same idea as `service-discovery-and-relabeling.md`, in order.

```
 (1) EXPORTERS expose metrics at /metrics (or /probe)
        node :9100   nginx :9113   backend :9101   mysql :9104   blackbox :9115
                          |
 (2) DISCOVERY      EC2 API finds tagged VMs (ec2_sd_configs), adds __meta_ec2_* labels
                          |
 (3) RELABEL        relabel_configs: keep the right tier, copy tags into labels (tier, name, env ...)
                          |
 (4) SCRAPE         every 15 s: GET http://<private-ip>:<port>/metrics
                          |   Prometheus also writes up, scrape_duration_seconds ...
                          |
 (5) METRIC RELABEL metric_relabel_configs: drop or rename samples (optional)
                          |
 (6) STORE          time series database on disk (/var/lib/prometheus)
                          |
 (7) RULES          recording rules (sli:availability:ratio_5m)  and  alert rules
                          |
 (8) ALERT          firing alerts go to Alertmanager (not in this stack yet)
                          |
 (9) NOTIFY         Slack, email, pager, with grouping and silences
                          |
(10) HUMAN          opens dashboard or queries, finds the cause, fixes, checks recovery
```

| Step | Config location | Default or custom matters here? |
|---|---|---|
| 1 | The exporter or the app | Defaults come installed. Custom metrics are exposed by your code on the same kind of endpoint |
| 2 to 5 | `prometheus.yml` (`prometheus-ec2-sd.yml`) | Same for both. A custom metric is picked up automatically once the port is scraped |
| 6 | Prometheus storage | Custom metrics add series, so watch cardinality |
| 7 | Rule files | Custom metrics enable SLIs and business alerts |
| 8 to 9 | Alertmanager | Not installed in this stack yet. The alert-responder idea fits here |
| 10 | Grafana, Prometheus UI | Not installed in this stack (no Grafana). Use the Prometheus UI |

**Key point:** Prometheus does not care whether a metric is default or custom. It scrapes both the same way. The difference is only in who wrote the code that exposes them.

Because the backend already exposes metrics on port 9101 and the `backend` job scrapes it, **any custom metric you add to the app appears in Prometheus after the next deploy, with no change to `prometheus.yml`.** Redeploying the backend is done with `terraform apply -replace=aws_instance.backend`, and discovery follows the new VM.

---

## 8. Following a problem through the layers

An incident trace for the expense app. Work from the user's side inward, because each layer narrows the cause.

| Step | Ask | Look at | Default or custom |
|---|---|---|---|
| 1 | Is the user hurt? | `probe_success{probe="alb"}`, the SLO burn rate alert | Default (black box) |
| 2 | Is it DNS or the certificate? | `blackbox_dns` probes, `probe_ssl_earliest_cert_expiry` | Default |
| 3 | Is it the edge? | ALB 5xx and target health (CloudWatch) | Default, other source |
| 4 | Is nginx alive? | `nginx_up`, `up{job="nginx"}` | Default |
| 5 | Is the backend answering? | `up{job="backend"}`, `rate(http_requests_total[5m])`, error ratio | Mixed |
| 6 | Is one route the problem? | `sum by (route) (rate(http_requests_total{status=~"5.."}[5m]))` | **Custom** |
| 7 | Is it slow, not failing? | p95 of `http_request_duration_seconds` | **Custom** |
| 8 | Is the database the cause? | `mysql_up`, connections vs max, slow queries | Default |
| 9 | Is a machine starved? | CPU, memory, disk for that `name` | Default |
| 10 | Did a deploy change this? | `expense_backend_build_info` (version or `APP_REF` label changed) | Default (in README) |
| 11 | Is it fixed? | Probe back to 1, error ratio back to normal, burn rate falling | Mixed |

Example story: the SLO alert fires, so `probe_success == 0` (step 1). nginx is up (step 4). The backend error ratio is high on `/api/expense` (step 6). MySQL connections are at 100% of the maximum (step 8). The cause is a connection leak in the backend, fixed by a deploy. You confirm it from the `expense_backend_build_info` label change and the error ratio dropping (steps 10 and 11).

Without the custom route-level metric in step 6, you would know "the backend is unhealthy" but not which endpoint, and the investigation would take much longer.

---

## 9. Naming and label rules

| Rule | Good | Bad |
|---|---|---|
| Use `snake_case` | `http_requests_total` | `HttpRequests` |
| Prefix with the app or subsystem | `expense_backend_build_info` | `build_info` |
| Use base units, written in the name | `_seconds`, `_bytes` | milliseconds, kilobytes |
| Counters end with `_total` | `expenses_created_total` | `expenses_created` |
| One metric name, many label values | `http_requests_total{status="500"}` | `http_requests_500_total` |
| Labels are low-cardinality | `route="/api/expense"`, `status="201"` | `user_id="8812"`, `request_id`, raw URLs with IDs |
| Use route templates | `/api/expense/:id` | `/api/expense/8812` |
| Write a useful `help` text | "HTTP requests handled" | empty |
| Do not put the unit or type in a label | `_seconds` in the name | `unit="seconds"` |

**Cardinality** is the number of unique label combinations. Each combination is its own series in the database. A label with thousands of values (user IDs, session IDs, full URLs) multiplies series and can overload Prometheus. Estimate before you add a label: `routes x methods x statuses`, for example 20 x 4 x 6 = 480 series, which is fine. Adding `user_id` with 10,000 users would make it 4.8 million.

Check what you have:

```promql
# series per job
count by (job) ({__name__=~".+"})

# the ten biggest metrics by series
topk(10, count by (__name__) ({__name__=~".+"}))
```

The second query is heavy. Run it rarely.

---

## 10. Hands-on labs

Prerequisite: the stack is applied and Prometheus is running. The ALB and four `t3.micro` VMs bill hourly. **Run `terraform destroy` when you finish.**

### Lab 1: Look at default metrics

1. SSH to the frontend VM (`terraform output ssh_commands`).
2. Run:

```bash
curl -s http://localhost:9100/metrics | head -40
curl -s http://localhost:9100/metrics | grep -c '^node_'
curl -s http://localhost:9113/metrics | grep '^nginx_'
```

3. Read the `# HELP` and `# TYPE` lines. They are the exporter's built-in documentation.

Expect: hundreds of `node_*` lines and a few `nginx_*` lines, with `nginx_up 1`.

### Lab 2: Compare tiers

1. In the Prometheus UI run `count by (job) ({__name__=~".+"})`.
2. Note which job has the most series. `node` usually does.
3. Run `up` and check all targets are 1.

### Lab 3: Look at the backend's metrics

1. On the backend VM: `curl -s http://localhost:9101/metrics | head -60`.
2. Find `expense_backend_build_info`, the metric the README mentions.
3. List every name the app exposes, with `grep -v '^#' | cut -d'{' -f1 | cut -d' ' -f1 | sort -u`.
4. For each name, mark it **default** (runtime or process) or **custom** (about expenses or requests).

Expect: you see which custom metrics already exist. If there is no request counter or latency histogram, section 3.3 is what to add.

### Lab 4: Create your own custom metric with the textfile collector

Goal: expose "age of the last backup" without changing any app code.

1. On the monitoring VM, create a directory and enable the collector. Edit the `node_exporter` systemd unit so `ExecStart` is:

```text
ExecStart=/opt/node_exporter/node_exporter --collector.textfile.directory=/var/lib/node_exporter/textfile
```

   Create the directory and restart:

```bash
sudo mkdir -p /var/lib/node_exporter/textfile
sudo chown node_exporter:node_exporter /var/lib/node_exporter/textfile
sudo systemctl daemon-reload && sudo systemctl restart node_exporter
```

2. Write a metric. Write to a temporary file, then rename it, so a scrape never reads a half-written file:

```bash
cat <<EOF | sudo tee /var/lib/node_exporter/textfile/lab.prom.tmp
# HELP lab_last_backup_timestamp_seconds Unix time of the last successful backup (example)
# TYPE lab_last_backup_timestamp_seconds gauge
lab_last_backup_timestamp_seconds $(date +%s)
EOF
sudo mv /var/lib/node_exporter/textfile/lab.prom.tmp /var/lib/node_exporter/textfile/lab.prom
```

3. Check: `curl -s http://localhost:9100/metrics | grep lab_last_backup`.
4. In the Prometheus UI, run `lab_last_backup_timestamp_seconds` and then `time() - lab_last_backup_timestamp_seconds` (the age in seconds).
5. Alert idea: `time() - lab_last_backup_timestamp_seconds > 86400` means no backup in 24 hours.

Note that a replaced VM starts from its userdata, so this change is lost on replacement. Put it in your own provisioning if you want to keep it.

### Lab 5: Follow one request

1. Open `https://expense.<domain>` and add an expense in the browser.
2. In the Prometheus UI, compare before and after for each hop:

```promql
nginx_http_requests_total
mysql_global_status_questions
```

3. If the backend has request or business counters, compare those as well.

Expect: the default counters rise by a few. Each rise is one hop of the flow in section 6.

### Lab 6: Add a custom metric to the backend (needs the backend repo)

1. In the backend repository, add the `expenses_created_total` counter from section 3.3 and increment it where an expense is saved.
2. Push to `main`, then redeploy: `terraform apply -replace=aws_instance.backend`.
3. Wait about a minute for discovery to find the new VM.
4. Create an expense in the app. Query `expenses_created_total`.

Expect: the counter appears and rises, with no change to `prometheus.yml`.

---

## 11. Common mistakes

1. **Only default metrics.** Everything shows green while users get wrong answers or errors. Add at least request, error and latency metrics per route.
2. **Instrumenting everything at once.** Thousands of unused series cost money and make dashboards hard to read. Add metrics to answer specific questions.
3. **High-cardinality labels.** User IDs, session IDs and raw URLs create millions of series.
4. **Alerting on causes.** "CPU above 80%" pages people when nothing is wrong. Alert on user-visible symptoms.
5. **Wrong metric type.** A counter modeled as a gauge loses resets. A gauge used with `rate()` gives nonsense.
6. **`rate()` on a gauge, or reading a counter directly.** A counter's raw value is meaningless. Use `rate()` or `increase()`.
7. **Averaging percentiles.** The average of two p95 values is not the p95. Use a histogram and `histogram_quantile()` on summed buckets.
8. **Units not in the name.** Mixing milliseconds and seconds breaks every dashboard.
9. **Forgetting to expose the port.** A new metrics port needs a security group rule and a scrape job. The stack opens port 9101 (and follows `METRICS_PORT`).
10. **Treating `up == 1` as healthy.** It only means the scrape worked.
11. **No documentation.** Without `help` text and an owner, nobody knows what a custom metric means a year later.
12. **Never deleting unused metrics.** Review them every few months.

---

## 12. Interview cheat sheet

- **Default vs custom metrics?** Default metrics come from a ready-made exporter or library and describe machines, processes and engines. Custom metrics are defined in your own code or scripts and describe your application and the business.
- **When do you add custom metrics?** When a question about users or the business cannot be answered by existing exporters: error rate and latency per route, business events, dependency timing. Start with defaults.
- **Which is more important?** Both. Defaults tell you why. Custom metrics and probes tell you whether users are hurt.
- **Name the four metric types.** Counter, gauge, histogram, summary.
- **How do you query a counter?** With `rate()` or `increase()`, never the raw value.
- **How do you get a latency percentile?** `histogram_quantile(0.95, sum by (le) (rate(<name>_bucket[5m])))`.
- **What is RED? What is USE?** RED (rate, errors, duration) is for request-handling services. USE (utilization, saturation, errors) is for resources.
- **What is cardinality and why does it matter?** The number of unique label combinations. Each is a separate time series, so unbounded labels such as user IDs can overload Prometheus.
- **How do you add a metric for software you cannot change?** Look for an existing exporter, then use the node_exporter textfile collector, or a SQL-style exporter. For short batch jobs, use Pushgateway.
- **Does Prometheus treat custom metrics differently?** No. It scrapes any endpoint the same way. Only the code that exposes them differs.
- **Walk through the end-to-end flow.** The user hits DNS, then the ALB, nginx, the backend and MySQL. Exporters on each hop expose metrics. Prometheus discovers the VMs, relabels, scrapes every 15 seconds, stores, evaluates rules, sends alerts to Alertmanager, and a person investigates from the user's side inward.
- **How do you trace a production problem?** Start with the user-facing symptom (probe or SLO alert), then move inward layer by layer, using custom route-level metrics to find which endpoint, and default metrics to find which resource.

---

## References

- Prometheus docs: Metric and label naming, Instrumentation best practices, Exporters and integrations, Pushgateway, `histogram_quantile`.
- `node_exporter` documentation: textfile collector.
- `prom-client` (Node.js client library) documentation.
- Google SRE Book: "Monitoring Distributed Systems" (the four golden signals).
- This repo: `README.md` (sections "On the VMs" and "Tags for EC2 service discovery"), `docs/service-discovery-and-relabeling.md`, `docs/sla-sli-slo.md`.
