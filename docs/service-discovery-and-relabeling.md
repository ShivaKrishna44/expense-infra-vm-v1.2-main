# Prometheus: Service Discovery, Relabeling, White Box and Black Box

Notes for the `expense-infra-vm-v1.2` stack. Four EC2 VMs (frontend, backend, mysql, monitoring) are tagged so Prometheus can find them by itself.

Status: the configs were written from the Prometheus docs and this stack's README. They have not been run against your deployment. Run `promtool check config` and look at the Targets page before trusting any change.

---

## Read this first (2-minute version)

Prometheus works in a loop:

```
1. FIND targets      -> service discovery lists them (EC2 API) and attaches labels
2. EDIT labels       -> relabel_configs choose which targets to keep and how to name them
3. SCRAPE            -> Prometheus fetches /metrics from each target
4. EDIT samples      -> metric_relabel_configs filter or rewrite the scraped metrics
5. STORE             -> samples are saved with their normal labels
6. ALERT             -> rules fire, alert_relabel_configs can edit alert labels
```

Five facts cover most of it:

| # | Fact |
|---|---|
| 1 | **Service discovery** means Prometheus asks AWS for the VM list instead of you typing IPs. |
| 2 | Every target is a **set of labels**. Relabeling edits that set before the scrape. |
| 3 | A label that **starts with `__`** is a scrape setting. Prometheus uses it and then **throws it away**. |
| 4 | A label that **does not start with `__`** is **stored** on every metric from that target. |
| 5 | To keep something from a `__` label, **copy it into a normal label**. |

**White box** monitoring reads the system's insides (CPU, MySQL connections). **Black box** monitoring tests from outside (is the site up, is the certificate valid). Use both. See section 8.

### Where do I look?

| I want to... | Go to |
|---|---|
| Understand why we use discovery | Section 1 |
| Understand `__` labels and the scrape cycle | Section 2 |
| Make Prometheus find the EC2 VMs | Section 3 |
| Write a relabel rule | Section 4 |
| Copy a working config for this stack | Section 5 |
| Use DNS, file or Kubernetes discovery | Section 6 |
| Monitor the site from outside | Section 8 |
| Practice step by step | Section 9 |
| Understand the real `prometheus-ec2-sd.yml` line by line | Section 12 |
| See every kind of label in one place (request, helper, automatic, `__name__`, `up`) | Section 13 |
| Fix something that is not working | Section 10 |
| Revise for an interview | Section 11 |

## Contents

1. [Why service discovery](#1-why-service-discovery)
2. [Labels and the scrape cycle](#2-labels-and-the-scrape-cycle)
3. [EC2 service discovery](#3-ec2-service-discovery)
4. [Relabeling: how to write a rule](#4-relabeling-how-to-write-a-rule)
5. [Working config for this stack](#5-working-config-for-this-stack)
6. [Other discovery methods](#6-other-discovery-methods)
7. [Reload, check and verify](#7-reload-check-and-verify)
8. [White box and black box monitoring](#8-white-box-and-black-box-monitoring)
9. [Hands-on labs](#9-hands-on-labs)
10. [Debugging and common mistakes](#10-debugging-and-common-mistakes)
11. [Interview cheat sheet](#11-interview-cheat-sheet)
12. [Walkthrough of `prometheus-ec2-sd.yml` (the real config)](#12-walkthrough-of-prometheus-ec2-sdyml-the-real-config)
13. [The five groups of labels](#13-the-five-groups-of-labels)

---

## 1. Why service discovery

**In one line:** discovery keeps the target list correct when VMs change, with no manual edits.

With `static_configs` you type each IP:

```yaml
- targets: ["10.0.1.25:9100"]
```

When a VM is replaced (for example `terraform apply -replace=aws_instance.backend`), it gets a new private IP. The static config keeps scraping the old IP and the target goes down.

With service discovery, Prometheus asks the EC2 API for the current list on a schedule. New VMs appear, terminated VMs disappear, replaced VMs follow.

| | Static config | Service discovery |
|---|---|---|
| New VM | Edit file and reload | Appears at next refresh |
| Replaced VM (new IP) | Target down until you edit | Follows automatically |
| Terminated VM | Stays as a dead target | Disappears |
| Setup | None | IAM permission and tags |
| Good for | A few fixed hosts, labs | Cloud fleets, autoscaling |

---

## 2. Labels and the scrape cycle

**In one line:** a target is a set of labels. `__` labels guide the scrape and are discarded. Normal labels are stored.

### 2.1 The two kinds of label

| Label name | Meaning | After relabeling |
|---|---|---|
| Starts with `__` | A scrape setting or discovery information. Prometheus uses it to decide how to scrape | **Thrown away** |
| Does **not** start with `__` | A normal label | **Kept** and stored on every metric from that target |

Example, one target before and after:

```text
Before (what discovery returns)                After (what is stored)
__address__          = 10.0.1.25:9100          instance = expense-backend
__meta_ec2_tag_Tier  = backend                 tier     = backend
__meta_ec2_tag_Name  = expense-backend         job      = node
__metrics_path__     = /metrics
job                  = node
```

The `__` labels did their job (where to connect, which tag to read) and are gone. `instance`, `tier` and `job` stay because they are normal labels.

To keep a value, copy it:

```yaml
- source_labels: [__meta_ec2_tag_Tier]   # a __ label, will be discarded
  target_label: tier                     # a normal label, will be stored
```

### 2.2 Two groups of `__` labels

| Group | Examples | What it does |
|---|---|---|
| Scrape settings Prometheus reads | `__address__`, `__scheme__`, `__metrics_path__`, `__param_<name>` | Builds the request: `<scheme>://<__address__><__metrics_path__>?<params>` |
| Discovery information | `__meta_ec2_*`, `__meta_kubernetes_*` | Data from discovery for your rules to read. Nothing uses it unless you copy it |

**Exception:** `__name__` also starts with `__` but is **kept**. It is the metric name (`node_load1`). You can match it in `metric_relabel_configs` to drop or rename metrics.

### 2.3 Default labels

- `instance` defaults to the final `__address__` (for example `10.0.1.25:9100`) unless a rule sets it.
- `job` defaults to the `job_name`.

So `up{instance="mysql"}` only works if a rule set `instance` to `mysql`. This stack's real config (`prometheus-ec2-sd.yml`) leaves `instance` as `<private-ip>:<port>` and puts the VM name in a separate `name` label, so you query `up{name="expense-mysql"}`. See section 12.

### 2.4 The scrape cycle and the four relabel hooks

| Step | What happens | Relabel hook |
|---|---|---|
| 1. Identify targets | Discovery returns targets with `__meta_*` labels. Rules pick targets and set labels | `relabel_configs` |
| 2. Scrape | Prometheus fetches `/metrics` from the final `__address__` | none |
| 3. Store | Samples are filtered or rewritten, then saved with the normal labels | `metric_relabel_configs` |
| 4. Alerts | Alert rules run on stored data. Alert labels can be edited before Alertmanager | `alert_relabel_configs` |

There is a fourth hook, `write_relabel_configs` under `remote_write`. It filters what is sent to long-term storage.

**Which hook?**
- The answer depends on **where the target lives** (tags, IP, zone): `relabel_configs`.
- The answer depends on **the metric name or its labels**: `metric_relabel_configs`.

---

## 3. EC2 service discovery

**In one line:** Prometheus asks the EC2 API for VMs, filtered by tag, and scrapes their private IPs.

### 3.1 What Terraform already set up

- Every instance has these tags:

| Instance | `Monitoring` | `Project` | `Tier` | `Component` |
|---|---|---|---|---|
| `expense-mysql` | `true` | `expense` | `db` | `mysql` |
| `expense-backend` | `true` | `expense` | `backend` | `expense-service` |
| `expense-frontend` | `true` | `expense` | `frontend` | `nginx` |
| `expense-monitoring` | `true` | `expense` | `monitoring` | `prometheus` |

- The monitoring VM has the instance role `expense-prometheus` with `ec2:DescribeInstances` and `ec2:DescribeAvailabilityZones`. **No credentials go in `prometheus.yml`.**
- Exporter ports are open from the VPC, so scraping private IPs works.

### 3.2 Smallest working config

```yaml
scrape_configs:
  - job_name: "node"
    ec2_sd_configs:
      - region: us-east-1
        port: 9100
        refresh_interval: 60s
        filters:
          - name: tag:Monitoring
            values: ["true"]
```

| Field | Meaning |
|---|---|
| `region` | Must match the stack's `aws_region` |
| `port` | Added to the private IP. The default is 80, which is almost never right |
| `refresh_interval` | How often EC2 is queried. Default 60s |
| `filters` | Sent to EC2, so only matching VMs come back |

**One discovery config gives one port per VM.** MySQL runs two exporters (9100 and 9104), so you need two jobs.

### 3.3 `filters` or relabel `keep`?

| | `filters` | `relabel_configs` with `keep` |
|---|---|---|
| Runs | In the EC2 API call | In Prometheus, after discovery |
| Matching | Exact values | Regex |
| Dropped targets visible in UI | No | Yes (under "Dropped") |

Use `filters` for the broad cut (`Monitoring=true`). Use `keep` for finer rules (`Tier=db`). If a VM is missing and you used `filters`, the UI cannot tell you why.

### 3.4 Labels EC2 gives you

| Label | Example |
|---|---|
| `__meta_ec2_instance_id` | `i-0abc123...` |
| `__meta_ec2_instance_type` | `t3.micro` |
| `__meta_ec2_instance_state` | `running` |
| `__meta_ec2_private_ip` | `10.0.1.25` |
| `__meta_ec2_public_ip` | `54.x.x.x` |
| `__meta_ec2_availability_zone` | `us-east-1a` |
| `__meta_ec2_subnet_id`, `__meta_ec2_vpc_id` | `subnet-...`, `vpc-...` |
| `__meta_ec2_tag_<key>` | `__meta_ec2_tag_Tier` = `db` |

Tag rules:
- Tag keys are **case-sensitive**. `Tier` gives `__meta_ec2_tag_Tier`, not `..._tier`.
- Characters other than letters, digits and `_` in a tag key become `_`.

The full list is in the Prometheus docs under `ec2_sd_config`.

---

## 4. Relabeling: how to write a rule

**In one line:** a rule reads labels, matches a regex, and writes, keeps or drops. Rules run in order.

### 4.1 Anatomy of a rule

```yaml
- source_labels: [__meta_ec2_tag_Tier]   # labels to read
  separator: ";"                         # joins several values (default ";")
  regex: "(.*)"                          # matched against the joined value (default "(.*)")
  target_label: tier                     # where to write (for replace)
  replacement: "$1"                      # what to write (default "$1")
  action: replace                        # default action
```

| Field | Default |
|---|---|
| `action` | `replace` |
| `regex` | `(.*)` |
| `replacement` | `$1` |
| `separator` | `;` |

### 4.2 Five rules to remember

1. **The regex is fully anchored.** `regex: db` means `^db$`. To match part of a value, use `front.*`.
2. Several `source_labels` are joined with the separator, for example `value1;value2`.
3. A **missing label** counts as an empty string.
4. `$1`, `$2` refer to regex capture groups. `replace` does nothing if the regex does not match.
5. Rules run **in order**. Each sees the result of the previous one.

### 4.3 Actions

| Action | What it does |
|---|---|
| `replace` | Writes `replacement` into `target_label` when the regex matches |
| `keep` | Keeps targets that match, drops the rest |
| `drop` | Drops targets that match |
| `labelmap` | Copies labels whose **name** matches the regex to a new name |
| `labeldrop` | Removes labels whose **name** matches |
| `labelkeep` | Keeps only labels whose **name** matches |
| `hashmod` | Sets a label to a hash of the source labels, modulo `modulus`. Used to split targets across several Prometheus servers |
| `lowercase` / `uppercase` | Converts the value and writes it to `target_label` |
| `keepequal` / `dropequal` | Keep or drop when a source label equals `target_label` (rare) |

### 4.4 Examples

```yaml
# Copy a tag into a label
- source_labels: [__meta_ec2_tag_Tier]
  target_label: tier

# Keep only the db tier
- source_labels: [__meta_ec2_tag_Tier]
  regex: db
  action: keep

# Drop the monitoring VM
- source_labels: [__meta_ec2_tag_Tier]
  regex: monitoring
  action: drop

# Copy ALL tags: __meta_ec2_tag_Tier -> ec2_tag_Tier
- regex: __meta_ec2_tag_(.+)
  replacement: ec2_tag_$1
  action: labelmap

# Use the Name tag as the instance label
- source_labels: [__meta_ec2_tag_Name]
  target_label: instance
```

### 4.5 Changing the address

Prometheus connects to `__address__`. To keep the host and change the port:

```yaml
- source_labels: [__address__]
  regex: "([^:]+)(?::\\d+)?"
  replacement: "$1:9113"
  target_label: __address__
```

### 4.6 Special labels Prometheus reads

| Label | Controls |
|---|---|
| `__address__` | `host:port` to scrape |
| `__scheme__` | `http` or `https` |
| `__metrics_path__` | Path, default `/metrics` |
| `__param_<name>` | URL query parameter `?<name>=...` |
| `job`, `instance` | Identity labels on every series |

### 4.7 Dropping noisy metrics after the scrape

`metric_relabel_configs` works on scraped samples:

```yaml
metric_relabel_configs:
  - source_labels: [__name__]
    regex: "go_.*"
    action: drop
```

Dropped samples are gone for good. Check dashboards and alerts first.

---

## 5. Working config for this stack

> **The real config is `prometheus-ec2-sd.yml` in the stack folder. Section 12 walks through it.** The config below is a simplified teaching version. The difference that matters: here `instance` is set from the `Name` tag, but the real file leaves `instance` as `<ip>:<port>` and stores the name in a `name` label. When they disagree, the real file is right.

**In one line:** one job per exporter port, each limited to the right tier by tag.

Put this in `/etc/prometheus/prometheus.yml` on the monitoring VM. It replaces the default config. **Keep a copy in git.** A replaced monitoring VM starts from the default config again.

| Job | Port | Which VMs | Why |
|---|---|---|---|
| `prometheus` | 9090 | Prometheus itself | Self-monitoring |
| `node` | 9100 | All 4 tagged VMs | CPU, memory, disk |
| `mysql` | 9104 | `Tier=db` | MySQL metrics |
| `nginx` | 9113 | `Tier=frontend` | NGINX metrics |
| `backend` | 9101 | `Tier=backend` | App metrics |

```yaml
global:
  scrape_interval: 15s
  evaluation_interval: 15s

scrape_configs:
  - job_name: "prometheus"
    static_configs:
      - targets: ["localhost:9090"]

  # node_exporter on every tagged VM
  - job_name: "node"
    ec2_sd_configs:
      - region: us-east-1
        port: 9100
        refresh_interval: 60s
        filters:
          - name: tag:Monitoring
            values: ["true"]
          - name: tag:Project
            values: ["expense"]
    relabel_configs:
      - source_labels: [__meta_ec2_tag_Name]
        target_label: instance
      - source_labels: [__meta_ec2_tag_Tier]
        target_label: tier
      - source_labels: [__meta_ec2_tag_Component]
        target_label: component
      - source_labels: [__meta_ec2_availability_zone]
        target_label: az

  # mysqld_exporter, db tier only
  - job_name: "mysql"
    ec2_sd_configs:
      - region: us-east-1
        port: 9104
        filters:
          - name: tag:Monitoring
            values: ["true"]
    relabel_configs:
      - source_labels: [__meta_ec2_tag_Tier]
        regex: db
        action: keep
      - source_labels: [__meta_ec2_tag_Name]
        target_label: instance
      - source_labels: [__meta_ec2_tag_Tier]
        target_label: tier

  # NGINX exporter, frontend tier only
  - job_name: "nginx"
    ec2_sd_configs:
      - region: us-east-1
        port: 9113
        filters:
          - name: tag:Monitoring
            values: ["true"]
    relabel_configs:
      - source_labels: [__meta_ec2_tag_Tier]
        regex: frontend
        action: keep
      - source_labels: [__meta_ec2_tag_Name]
        target_label: instance
      - source_labels: [__meta_ec2_tag_Tier]
        target_label: tier

  # Backend app metrics, backend tier only
  - job_name: "backend"
    ec2_sd_configs:
      - region: us-east-1
        port: 9101
        filters:
          - name: tag:Monitoring
            values: ["true"]
    relabel_configs:
      - source_labels: [__meta_ec2_tag_Tier]
        regex: backend
        action: keep
      - source_labels: [__meta_ec2_tag_Name]
        target_label: instance
      - source_labels: [__meta_ec2_tag_Tier]
        target_label: tier
```

Notes:
- **Expected targets for these five jobs: 8 up.** node x4, mysql, nginx, backend, prometheus. The real file adds black box jobs, so it shows 16 (section 12.7).
- The monitoring VM runs `node_exporter` too, so the `node` job picks it up. That is intended.
- In this simplified version `instance` comes from the `Name` tag. The real file uses a separate `name` label instead (section 12.4).
- Two jobs can share an `instance` value, because `job` differs. Two targets **in the same job** must not share one, or their series collide. Each `Name` here is unique.
- If you set `METRICS_PORT` in `backend_extra_env`, change the `backend` job's `port` to match.
- Region is `us-east-1`, as in your `terraform.tfvars`. Change it if `aws_region` changes.

---

## 6. Other discovery methods

| Method | Config key | Use it when |
|---|---|---|
| Static | `static_configs` | A few fixed hosts, labs, Prometheus itself |
| EC2 | `ec2_sd_configs` | VMs on AWS (this stack) |
| File | `file_sd_configs` | Anything you can script. Prometheus watches a JSON or YAML file |
| DNS | `dns_sd_configs` | Targets behind A, AAAA or SRV records |
| Kubernetes | `kubernetes_sd_configs` | Pods, services, nodes on EKS |
| Consul | `consul_sd_configs` | Services registered in Consul |
| HTTP | `http_sd_configs` | An internal API returns the list |

### DNS discovery with this stack's Route53 records

```yaml
- job_name: "mysql-dns"
  dns_sd_configs:
    - names: ["mysql.vosukula.online"]
      type: A
      port: 9104
```

It works inside the VPC, but EC2 discovery is better here. DNS gives only an IP. There are no tags, tier or instance ID.

### File discovery

```yaml
- job_name: "file-targets"
  file_sd_configs:
    - files: ["/etc/prometheus/targets/*.json"]
      refresh_interval: 1m
```

`/etc/prometheus/targets/extra.json`:

```json
[
  {
    "targets": ["10.0.1.99:9100"],
    "labels": { "tier": "external", "owner": "platform" }
  }
]
```

Prometheus picks up file changes without a reload.

### Kubernetes (EKS)

Same idea. `kubernetes_sd_configs` with `role: pod` gives labels like `__meta_kubernetes_pod_name`. A common pattern keeps only pods annotated `prometheus.io/scrape: "true"`. With `kube-prometheus-stack` you normally write `ServiceMonitor` and `PodMonitor` objects, and the operator turns them into the same config.

---

## 7. Reload, check and verify

```bash
sudo vi /etc/prometheus/prometheus.yml
promtool check config /etc/prometheus/prometheus.yml
sudo systemctl reload prometheus      # SIGHUP: re-reads config, no restart
```

Then open `http://<PROMETHEUS_PUBLIC_IP>:9090` (use `http://`, not `https://`):

| Page | Shows |
|---|---|
| **Status > Service Discovery** | What discovery returned, with `__` labels **before** relabeling, and which targets were dropped |
| **Status > Targets** | Final targets and normal labels, scrape URL, last error |

Compare the two pages to see what each rule kept and dropped. If a reload does nothing, there is a syntax error: Prometheus keeps the old config. Check `journalctl -u prometheus -n 50`.

---

## 8. White box and black box monitoring

**In one line:** white box explains why. Black box tells you whether it works. Use both.

| | White box | Black box |
|---|---|---|
| Idea | You know the internals and read them directly | You test from outside, like a user |
| Answers | Why is it slow or broken? | Is it working right now? |
| Data from | Exporters inside the system | Probes sent from outside |
| Examples | CPU, memory, MySQL connections, nginx requests | Site up? DNS resolves? Certificate expiry? Response time? |
| Tool here | `node_exporter`, `mysqld_exporter`, NGINX exporter, backend `/metrics` | `blackbox_exporter` |
| Weakness | All internals look healthy while users still cannot reach the site | Shows a problem exists, not the cause |

Example: a probe of `https://expense.<domain>` fails (black box detects it). The MySQL metrics show connections maxed out (white box explains it).

**Your stack today:** sections 3 to 5 are all white box. The README says there is no `blackbox_exporter` yet, so black box is the missing half.

### 8.1 What black box checks

| Check | Tells you |
|---|---|
| HTTP | Up or down, status code, response time |
| DNS | Name resolves, lookup time |
| TLS | When the certificate expires |
| TCP | A port accepts connections |
| ICMP | Host answers ping (often blocked on AWS) |

### 8.2 How it works

Prometheus does not scrape the website. It asks `blackbox_exporter` (port 9115) to probe it, and the exporter returns the result as metrics.

```
Prometheus --> blackbox_exporter:9115/probe?target=https://expense.<domain>&module=http_2xx
                      |  makes the real HTTPS request
                      v
               https://expense.<domain>
```

Relabeling makes this work:

```yaml
scrape_configs:
  - job_name: "blackbox_http"
    metrics_path: /probe
    params:
      module: [http_2xx]
    static_configs:
      - targets:
          - https://expense.vosukula.online
    relabel_configs:
      - source_labels: [__address__]       # 1. move the real target into ?target=
        target_label: __param_target
      - source_labels: [__param_target]    # 2. keep the URL as the instance label
        target_label: instance
      - target_label: __address__          # 3. scrape the exporter, not the website
        replacement: localhost:9115
```

This is section 2 in action. `__address__` and `__param_target` are scrape settings, used and discarded. `instance` is a normal label, so it is stored as `instance="https://expense.vosukula.online"`.

### 8.3 Exporter modules

Modules go in the exporter's own `blackbox.yml`, not in `prometheus.yml`:

```yaml
modules:
  http_2xx:
    prober: http
    timeout: 10s
    http:
      method: GET
      preferred_ip_protocol: ip4

  tcp_connect:
    prober: tcp
    timeout: 5s

  dns_a:
    prober: dns
    timeout: 5s
    dns:
      query_name: expense.vosukula.online
      query_type: A
      preferred_ip_protocol: ip4
```

For DNS probes, the **module** holds the name to look up and the **target** is the DNS server to ask (for example `8.8.8.8`).

### 8.4 Metrics you get

| Metric | Meaning |
|---|---|
| `probe_success` | 1 passed, 0 failed |
| `probe_duration_seconds` | Total probe time |
| `probe_http_status_code` | HTTP status returned |
| `probe_http_duration_seconds` | Time per phase (resolve, connect, tls, processing, transfer) |
| `probe_dns_lookup_time_seconds` | DNS lookup time |
| `probe_ssl_earliest_cert_expiry` | Certificate expiry as a Unix timestamp |

### 8.5 Alert rules

Save in a rules file and list it under `rule_files:` in `prometheus.yml`.

```yaml
groups:
  - name: blackbox
    rules:
      - alert: SiteDown
        expr: probe_success{job="blackbox_http"} == 0
        for: 2m
        labels:
          severity: critical
        annotations:
          summary: "{{ $labels.instance }} is not answering probes"

      - alert: SlowResponse
        expr: probe_duration_seconds{job="blackbox_http"} > 2
        for: 5m
        labels:
          severity: warning

      - alert: CertificateExpiringSoon
        expr: (probe_ssl_earliest_cert_expiry{job="blackbox_http"} - time()) / 86400 < 14
        labels:
          severity: warning
        annotations:
          summary: "Certificate for {{ $labels.instance }} expires in under 14 days"
```

`for: 2m` stops a single failed probe from paging someone.

### 8.6 Where to run the exporter

| Location | Result |
|---|---|
| On the Prometheus VM | Simplest, fine for the lab. If the VPC or Prometheus itself fails, the probe fails with it |
| On a host **outside** your infrastructure | Closer to what a real user sees. The usual production choice |
| Several locations | Shows whether an outage is regional |

For the lab, install it on `expense-monitoring`. Prometheus scrapes it on `localhost:9115`, so you do not need to open port 9115. Download the release from the `prometheus/blackbox_exporter` GitHub releases page and check its SHA-256, as the userdata does for the other exporters.

---

## 9. Hands-on labs

Prerequisite: the stack is applied (four tagged VMs, Prometheus running). The ALB and four `t3.micro` VMs bill hourly. **Run `terraform destroy` when you finish.**

### Lab 1: See what discovery returns

1. SSH to the monitoring VM (`terraform output ssh_commands`).
2. Put only the minimal `node` job from section 3.2 in `prometheus.yml`, check it, reload.
3. Open **Status > Service Discovery**, click the `node` job, expand a target.

Expect: four targets, each with the full `__meta_ec2_*` label set including `__meta_ec2_tag_Tier`.

### Lab 2: Rename and tag targets

1. Add the `relabel_configs` from the `node` job in section 5. Check and reload.
2. Open **Status > Targets** and read the labels column.

Expect: extra labels `name="expense-mysql"`, `tier="db"`, `component="mysql"` next to `instance="10.0.x.x:9100"`. Try these queries:

```promql
up{job="node"}
node_load1{tier="backend"}
up{name="expense-mysql"}
```

### Lab 3: Select a subset with `keep`

1. Add the `mysql` job from section 5. Reload.
2. Open **Status > Service Discovery**.

Expect: all four VMs are discovered, only `expense-mysql` is **active**, and the other three are under **dropped**. This is how you check a regex.

### Lab 4: Replace a VM and watch it follow

1. In the Terraform folder: `terraform apply -replace=aws_instance.backend`.
2. Watch the `backend` job on the Targets page.

Expect: the old target goes down or vanishes and the new one appears within about 60 seconds, with no edit to `prometheus.yml`. Counters on the new VM restart at 0, which `rate()` treats as a reset.

### Lab 5: Break it on purpose

| Break | Symptom |
|---|---|
| Change regex `db` to `DB` | `mysql` job has zero targets, all four are dropped |
| Write `tag:monitoring` instead of `tag:Monitoring` | No targets at all (tag keys are case-sensitive) |
| Remove `port:` | Targets scrape port 80 and fail |
| Change `region` | Nothing discovered, usually with no error |

### Lab 6: Drop a metric

1. Run `count({job="node", __name__=~"go_.*"})` and note the number.
2. Add the `metric_relabel_configs` drop rule from section 4.7. Reload and wait a minute or two.
3. Run the query again.

Expect: no new `go_*` samples. Old ones stay until retention removes them.

### Lab 7: Use the API

```bash
curl -s http://localhost:9090/api/v1/targets | jq '.data.activeTargets[] | {job: .labels.job, instance: .labels.instance, health, scrapeUrl}'
curl -s http://localhost:9090/api/v1/targets | jq '.data.droppedTargets | length'
```

### Lab 8: Black box probe

1. Install `blackbox_exporter` on the monitoring VM with the `http_2xx` module in `/etc/blackbox_exporter/blackbox.yml`. Run it as a systemd service.
2. Test it:

```bash
curl "http://localhost:9115/probe?target=https://expense.vosukula.online&module=http_2xx" | grep -E "probe_success|probe_duration_seconds"
```

3. Add the `blackbox_http` job from section 8.2 (or use the real file, section 12). Check, reload, confirm it is up under **Status > Targets**.
4. On the frontend VM run `sudo systemctl stop nginx`.
5. Within a minute or two, `probe_success` drops to 0 and `SiteDown` goes pending, then firing.
6. Also check `nginx_up` (white box). It drops too, yet `node_exporter` still reports the VM as healthy. That gap is why you need both views.
7. Start nginx again: `sudo systemctl start nginx`.

---

## 10. Debugging and common mistakes

### 10.1 Check in this order

| Step | Check | Tells you |
|---|---|---|
| 1 | `promtool check config /etc/prometheus/prometheus.yml` | YAML or field errors |
| 2 | **Status > Service Discovery** | What discovery returned and what was dropped |
| 3 | **Status > Targets** | Final targets, scrape URL, last error |
| 4 | `journalctl -u prometheus -n 50` | AWS errors such as `UnauthorizedOperation` |
| 5 | `curl http://<private-ip>:<port>/metrics` from the Prometheus VM | Whether the exporter answers |
| 6 | Instance role check (needs an IMDSv2 token on hardened instances) | Whether the role is attached |

### 10.2 Symptoms

| Symptom | Likely cause |
|---|---|
| Service Discovery page is empty | Wrong `region`, no VM matches `filters`, or the role is not attached |
| `UnauthorizedOperation` in the log | Instance profile missing or lacks `ec2:DescribeInstances` |
| Discovered but all dropped | A `keep` or `drop` regex does not match. It is anchored |
| Targets up but labels wrong | A rule ran in the wrong order |
| `context deadline exceeded` | Security group blocks the port, or you scrape a public IP when you should use the private one |
| `connection refused` | Exporter not running (`systemctl status <name>`) |
| A VM is missing | Its `Monitoring` tag is not `true`, or it is not `running` |
| Reload changed nothing | Syntax error, so the old config is still active |
| Duplicate or flapping series | Two targets in one job got the same labels, for example a repeated `Name` tag |

### 10.3 Common mistakes

1. **Forgetting the regex is anchored.** `regex: front` does not match `frontend`. Use `front.*`.
2. **Reading a `__meta_*` label after relabeling.** It is gone. Copy it into a normal label first.
3. **Leaving out `port:`** in `ec2_sd_configs`. The default is 80.
4. **Wrong tag case.** `__meta_ec2_tag_tier` does not exist. The tag is `Tier`.
5. **Mixing up the two blocks.** `relabel_configs` cannot see a metric name. `metric_relabel_configs` cannot see EC2 tags.
6. **`keep` with a regex that matches nothing.** It drops every target.
7. **High-cardinality labels.** Mapping every tag, or something like a request ID, creates a new series per value. Keep labels few and low-cardinality.
8. **Scraping private IPs from another VPC.** Here Prometheus is in the same VPC, so private IPs work. If you move it, set `__address__` from `__meta_ec2_public_ip` and add its IP to `monitoring_cidrs`.
9. **Dropping metrics you still need** for dashboards or alerts.
10. **Losing the config.** A replaced monitoring VM starts from the default. Keep `prometheus.yml` in git.

---

## 11. Interview cheat sheet

**Service discovery and relabeling**
- **What is service discovery?** Prometheus asks a source of truth (EC2 API, Kubernetes API, DNS, a file) for the target list and refreshes it on a schedule.
- **`relabel_configs` or `metric_relabel_configs`?** The first runs on targets before the scrape and decides what to scrape and with which labels. The second runs on scraped samples before storage.
- **What happens to labels that start with `__`?** They are used for the scrape and then discarded. Normal labels are stored. `__name__` is the exception.
- **How do you keep a `__meta_*` value?** Copy it into a normal label with a `replace` rule.
- **What does `keep` do?** Keeps matching targets and drops the rest.
- **Default `instance` label?** The final `__address__`.
- **Why does my regex not match?** It is fully anchored and must match the whole value.
- **Filters or relabeling for EC2?** Filters for broad selection and fewer API calls. Relabeling for regex logic and visible dropped targets.
- **How does Prometheus authenticate to EC2?** Through the instance role with `ec2:DescribeInstances`. No keys in the config.
- **How do you scale across several Prometheus servers?** `hashmod` on a stable label, then `keep` where the hash equals the server's shard number. Or use Thanos or Mimir.
- **Kubernetes?** Same idea. `kubernetes_sd_configs` or `ServiceMonitor` objects replace `ec2_sd_configs`, and annotations or labels replace tags.

**White box and black box**
- **Difference?** White box uses internal metrics to explain behavior. Black box tests from outside to see what users see.
- **Which one alerts on user impact?** Black box.
- **How does Prometheus use `blackbox_exporter`?** It scrapes `/probe` with `target` and `module` parameters. Relabeling moves the real target into `__param_target` and rewrites `__address__` to the exporter.
- **Why can everything look healthy while users fail?** Internal metrics do not cover DNS, the load balancer, certificates or the network path. A probe does.
- **Which certificate metric do you alert on?** `probe_ssl_earliest_cert_expiry`, converted to days remaining.

---

## 12. Walkthrough of `prometheus-ec2-sd.yml` (the real config)

**In one line:** this file is the config that runs on `expense-monitoring`. Everything above explains the ideas. This section explains the file.

Location: `prometheus-ec2-sd.yml` in the stack folder. On the VM it becomes `/etc/prometheus/prometheus.yml`. It has no credentials.

### 12.1 All jobs at a glance

| Job | Type | Target(s) | Port | What it measures | Kind |
|---|---|---|---|---|---|
| `prometheus` | static | `localhost:9090` | 9090 | Prometheus itself | White box |
| `node` | EC2 SD | every `Monitoring=true` VM | 9100 | CPU, memory, disk, network | White box |
| `nginx` | EC2 SD, keep `Tier=frontend` | frontend | 9113 | nginx connections and requests | White box |
| `backend` | EC2 SD, keep `Tier=backend` | backend | 9101 | App metrics at `/metrics` | White box |
| `mysql` | EC2 SD, keep `Tier=db` | mysql | 9104 | MySQL metrics | White box |
| `blackbox_http` | static + probe | `https://expense.vosukula.online`, `http://expense.vosukula.online` | 9115 | HTTPS works, certificate, HTTP redirects to HTTPS | Black box |
| `blackbox_dns` | static + probe | DNS servers `8.8.8.8` and `169.254.169.253` | 9115 | Names resolve | Black box |
| `blackbox_exporter` | static | `localhost:9115` | 9115 | The probe exporter's own health | White box |

### 12.2 The two steps in every EC2 job

The file's own header says it:

1. **`ec2_sd_configs`** asks AWS for instances tagged `Monitoring=true`. The filter runs in AWS, so only those VMs come back.
2. **`relabel_configs`** keeps the VMs this job is for (`action: keep` on the `Tier` tag), then copies tags onto the series as labels.

**One `ec2_sd_config` gives one target per VM at one port.** So each exporter port is its own job, and a VM with two exporters appears in two jobs. MySQL is in `node` (9100) and `mysql` (9104).

Why `node` has no `keep` rule: every tagged VM runs `node_exporter`, so every VM is a target.

### 12.3 What each relabel rule does

The same seven rules appear in each EC2 job. Each copies a `__meta_*` label (discarded after relabeling) into a normal label (stored):

| Source (`__` label, discarded) | Stored label | Example value | Use it to |
|---|---|---|---|
| `__meta_ec2_tag_Tier` | `tier` | `db` | Group by tier: `up{tier="db"}` |
| `__meta_ec2_tag_Component` | `component` | `mysql` | Pick one component |
| `__meta_ec2_tag_Project` | `project` | `expense` | Separate projects in a shared Prometheus |
| `__meta_ec2_tag_Environment` | `env` | `lab` | Separate lab, dev and prod |
| `__meta_ec2_tag_Name` | `name` | `expense-mysql` | Readable VM name in dashboards and alerts |
| `__meta_ec2_instance_id` | `instance_id` | `i-0abc123...` | Match a series to an AWS instance |
| `__meta_ec2_availability_zone` | `az` | `us-east-1a` | Compare AZs |

The `Environment` tag comes from the provider's `default_tags` in Terraform, so `env="lab"` is set automatically.

### 12.4 Why `instance` is left alone

The file comments say `instance stays <private-ip>:9100`. The config does not set `instance`, so it defaults to the final `__address__`. The VM name goes into a separate `name` label.

| Choice | Result |
|---|---|
| `instance` = `10.0.1.25:9100` (this file) | Unique per target. It shows the real scrape address, which helps when debugging |
| `instance` = `expense-mysql` | Readable, but two jobs on one VM share it, and a duplicate `Name` tag would collide |

The cost: the IP changes when a VM is replaced, so a series for `instance="10.0.1.25:9100"` ends and a new one starts. Query by `name` or `instance_id` to follow a VM across replacements:

```promql
up{name="expense-backend"}
node_load1{tier="backend"}
rate(node_cpu_seconds_total{mode!="idle", name="expense-mysql"}[5m])
```

### 12.5 The black box jobs

Both use the same four relabel rules. The order is not optional.

```yaml
relabel_configs:
  - source_labels: [__address__]       # (1) the website or DNS server  ->  ?target=
    target_label: __param_target
  - source_labels: [module]            # (2) the module label           ->  &module=
    target_label: __param_module
  - source_labels: [__param_target]    # (3) readable instance label
    target_label: instance
  - target_label: __address__          # (4) now connect to the exporter instead
    replacement: localhost:9115
```

| Rule | Reads | Writes | Why |
|---|---|---|---|
| 1 | `__address__` (what you listed under `targets`) | `__param_target` | The exporter needs the real target as `?target=` |
| 2 | `module` (a normal label from `static_configs`) | `__param_module` | The exporter needs the module as `&module=` |
| 3 | `__param_target` | `instance` | So the series says which site or DNS server it was, not `localhost:9115` |
| 4 | nothing | `__address__` | Prometheus now scrapes the exporter on `localhost:9115` |

**Rule 4 must be last.** Rules 1 and 3 still need the original `__address__` (or the value copied from it). If you overwrite it first, the real target is lost.

Result: Prometheus requests `http://localhost:9115/probe?target=<site>&module=<module>`, and the series carry `instance="<site>"`.

Because `module`, `probe`, `resolver` and `record` are normal labels, they are stored too. That is why you can query `probe_success{probe="alb_redirect"}`.

#### `blackbox_http` targets

| Target | `probe` label | Module | Checks |
|---|---|---|---|
| `https://expense.vosukula.online` | `alb` | `https_2xx` | HTTPS answers 2xx, plus certificate details |
| `http://expense.vosukula.online` | `alb_redirect` | `http_redirects_to_https` | Port 80 redirects to HTTPS, as the ALB listener should |

#### `blackbox_dns` targets

For DNS probes the **target is the DNS server to ask** and the **module holds the name to look up**.

| Target (DNS server) | `resolver` label | Module | `record` label | Checks |
|---|---|---|---|---|
| `8.8.8.8` | `public` | `dns_expense_a` | `expense.vosukula.online` | What the public sees |
| `169.254.169.253` | `vpc` | `dns_expense_a` | `expense.vosukula.online` | What the VMs see for the public name |
| `169.254.169.253` | `vpc` | `dns_frontend_a` | `frontend.vosukula.online` | The Route53 record for the frontend |
| `169.254.169.253` | `vpc` | `dns_backend_a` | `backend.vosukula.online` | The Route53 record for the backend |
| `169.254.169.253` | `vpc` | `dns_mysql_a` | `mysql.vosukula.online` | The Route53 record for mysql |

`169.254.169.253` is the Amazon VPC resolver. It only answers from inside the VPC, which is why the probe must run on a VM in the VPC. The `record` label is just a note for you. The exporter does not use it, so it must match the name inside the matching module.

**Every module named above must exist in the exporter's `blackbox.yml`:** `https_2xx`, `http_redirects_to_https`, `dns_expense_a`, `dns_frontend_a`, `dns_backend_a`, `dns_mysql_a`. A missing module makes the probe fail with an error and `probe_success` 0. Check with `curl "http://localhost:9115/probe?target=8.8.8.8&module=dns_expense_a"`.

### 12.6 Small details in the file

| Line | Meaning |
|---|---|
| `scrape_timeout: 10s` | Must be at most `scrape_interval` (15s here). Probes that need longer fail with `context deadline exceeded` |
| `metrics_path: /probe` | Black box jobs scrape `/probe`, not `/metrics` |
| `metrics_path: /metrics` on `backend` | The default, written out for clarity |
| Static `labels` on the `prometheus` job | There is no discovery for this target, so `tier`, `component`, `project`, `env` and `name` are written by hand to match the discovered jobs |
| `blackbox_exporter` job | Watches the probe exporter. If it dies, every probe fails, and this job tells you why |

### 12.7 Expected targets

| Job | Targets | Count |
|---|---|---|
| `prometheus` | 1 | 1 |
| `node` | frontend, backend, mysql, monitoring | 4 |
| `nginx` | frontend | 1 |
| `backend` | backend | 1 |
| `mysql` | mysql | 1 |
| `blackbox_http` | 2 URLs | 2 |
| `blackbox_dns` | 5 lookups | 5 |
| `blackbox_exporter` | 1 | 1 |
| **Total** | | **16** |

A target being **up** for `blackbox_*` only means the exporter answered. Check `probe_success` for whether the site or lookup passed. A site that is down still shows `up == 1`.

### 12.8 Useful queries

```promql
# Are all scrape targets reachable?
up == 0

# Which probes are failing?
probe_success == 0

# HTTPS and redirect checks, by probe label
probe_success{job="blackbox_http", probe="alb"}
probe_success{job="blackbox_http", probe="alb_redirect"}

# DNS: public resolver versus VPC resolver
probe_success{job="blackbox_dns", resolver="public"}
probe_success{job="blackbox_dns", resolver="vpc"}

# Days until the certificate expires
(probe_ssl_earliest_cert_expiry{job="blackbox_http", probe="alb"} - time()) / 86400

# Response time of the site
probe_duration_seconds{job="blackbox_http", probe="alb"}

# Everything about one VM, following it across replacements
{name="expense-backend"}
```

### 12.9 How to change the file safely

| I want to... | Change |
|---|---|
| Add a new exporter on a VM | Copy a job, change `job_name`, `port` and the `keep` regex |
| Monitor a new tier | Tag the VM `Monitoring=true` and a new `Tier`, then add a job with `keep` for that tier |
| Add a label from another tag | Add a rule: `source_labels: [__meta_ec2_tag_<Key>]` and `target_label: <name>` |
| Probe another URL | Add it under `blackbox_http` `static_configs` with a `module` label, and make sure the module exists |
| Change region | Edit every `region:` line (it is repeated in four jobs) |
| Change the backend port | Edit `port: 9101` in `backend` and keep it equal to `METRICS_PORT` |

Always run `promtool check config /etc/prometheus/prometheus.yml`, then `sudo systemctl reload prometheus`. Keep the file in git. A replaced monitoring VM starts from the default config.

### 12.10 Problems the file design avoids

- **Repeated rule blocks.** The seven label rules are copied into each EC2 job. It is verbose but simple to read. Teams that want less repetition usually generate the file from a template (Ansible, Terraform or Helm).
- **Label collision.** Each job keeps `instance` as `ip:port`, so no two targets in a job can collide.
- **Silent failures.** The black box jobs and the `blackbox_exporter` job together tell you whether a failure is the site, the lookup or the probe tool itself.

---

## 13. The five groups of labels

**In one line:** every label Prometheus handles falls into one of five groups. Knowing the group tells you what the label does, where it comes from, and whether it is stored.

| Group | Name | Starts with | Stored on the series? |
|---|---|---|---|
| 1 | Labels that **build the request** | `__` | No, used for the scrape and discarded |
| 2 | **Helper** labels from service discovery | `__meta_` | No, unless you relabel them into normal labels |
| 3 | Labels Prometheus **adds automatically** | no `__` | Yes |
| 4 | Labels that exist **only after the scrape** | `__name__` | Yes (the metric name) |
| 5 | **Metrics** Prometheus creates for every target | not labels, these are metrics | Yes |

This section builds on section 2, which explains why `__` labels are discarded and normal labels are kept.

### 13.1 Group 1: labels that build the request

These come from service discovery or from your YAML. Prometheus uses them to build the request URL, then discards them.

The target URL:

```text
http://<exporter-ip>:<port-no>/metrics
```

| Label | Value | Default | Set in YAML with |
|---|---|---|---|
| `__scheme__` | `http` or `https` | `http` | `scheme:` in the job |
| `__address__` | `IP:port` | none, you provide it | `targets:` (the YAML sets the address) |
| `__metrics_path__` | `/metrics` | `/metrics` | `metrics_path:` in the job |
| `__scrape_interval__` | for example `15s` | `1m` (this stack sets `15s` in `global`) | `scrape_interval:` in `global` or the job |
| `__scrape_timeout__` | for example `10s` | `10s` | `scrape_timeout:` in `global` or the job |
| `__param_<name>` | any value | none | `params:` in the job, or a relabel rule |

Prometheus's own defaults are 1 minute for `scrape_interval` and 10 seconds for `scrape_timeout`. This stack's `prometheus-ec2-sd.yml` sets `scrape_interval: 15s` and `scrape_timeout: 10s` under `global`.

These labels exist only to help Prometheus build the request. Example with a parameter:

```text
http://10.0.2.200:9101/metrics?key=value
```

That URL comes from:

| Part | Label |
|---|---|
| `http` | `__scheme__` |
| `10.0.2.200:9101` | `__address__` |
| `/metrics` | `__metrics_path__` |
| `?key=value` | `__param_key` = `value` |

A `__param_<name>` label becomes the query parameter `<name>`. The black box jobs use this: `__param_target` and `__param_module` become `?target=...&module=...` on the call to `blackbox_exporter` (section 12.5).

### 13.2 Group 2: helper labels (`__meta_*`)

- They come from **service discovery**. For EC2 they are `__meta_ec2_*`, for Kubernetes `__meta_kubernetes_*`.
- They are usually **deleted after the scrape**.
- To keep one, **relabel it into a normal label** with `relabel_configs`. A normal label is stored inside every sample from that target.

```yaml
relabel_configs:
  - source_labels: [__meta_ec2_tag_Tier]    # helper label, will be deleted
    target_label: tier                      # normal label, kept in every sample
```

### 13.3 Group 3: labels Prometheus adds automatically

| Label | Value | Where it comes from |
|---|---|---|
| `job` | the `job_name` | The job in `scrape_configs` |
| `instance` | the final `__address__` | The target's `host:port`, unless a rule sets it |

Example: job `mysql` scraping `10.0.2.200:9104` gives `job="mysql"` and `instance="10.0.2.200:9104"`. A relabel rule that sets `instance` overrides the default (the black box jobs do this).

### 13.4 Group 4: labels that exist only after the scrape

Before the scrape, a target has no metric names. The names appear when Prometheus reads the exporter's response. Example samples from one scrape:

```text
go_sched_gomaxprocs_threads 1
go_threads 5
process_resident_memory_bytes 25165824
```

Each metric name is stored as the label `__name__`:

```text
__name__ = "go_threads"
__name__ = "process_resident_memory_bytes"
```

`__name__` is the one `__` label that is **kept**. You can only match it in `metric_relabel_configs`, because `relabel_configs` runs before the scrape, when no metric names exist.

Example: drop the garbage-collection metrics before storing them:

```yaml
metric_relabel_configs:
  - source_labels: [__name__]
    regex: "go_gc.*"
    action: drop
```

The setting is spelled `metric_relabel_configs`. Dropped samples are not stored, so only drop what no dashboard or alert uses.

### 13.5 Group 5: metrics Prometheus creates for every target

These are not labels. They are extra **metrics** that Prometheus writes for every target after each scrape, whether or not the exporter provides them.

| Metric | Meaning |
|---|---|
| `up` | `1` if Prometheus reached the target and the scrape worked, `0` if not |
| `scrape_duration_seconds` | How long the scrape took |
| `scrape_samples_scraped` | How many samples the target returned |
| `scrape_samples_post_metric_relabeling` | How many samples were left after `metric_relabel_configs` |
| `scrape_series_added` | Approximate count of new series in this scrape |

The pattern is `scrape_*`.

**`up` is the main one.** Prometheus adds it for every target. If Prometheus can reach the exporter, `up` is `1`. If it cannot, `up` is `0`. This is what a "target down" alert uses:

```promql
up == 0
```

`up` only means the scrape succeeded. It says nothing about whether the application is healthy. For example, `up{job="blackbox_http"}` is `1` when `blackbox_exporter` answered, even if the website it probed is down. Check `probe_success` for that (section 12.7).

### 13.6 One target, all five groups

```text
Group 1 (request, discarded)        Group 2 (helper, discarded unless copied)
  __scheme__       = http             __meta_ec2_tag_Tier = db
  __address__      = 10.0.2.200:9104  __meta_ec2_tag_Name = expense-mysql
  __metrics_path__ = /metrics         __meta_ec2_availability_zone = us-east-1a
  __scrape_interval__ = 15s
  __scrape_timeout__  = 10s
              |
              |  relabel_configs: keep, copy tags into normal labels
              v
Group 3 (added automatically)       Normal labels you copied
  job      = mysql                    tier = db
  instance = 10.0.2.200:9104          name = expense-mysql
                                      az   = us-east-1a
              |
              |  scrape http://10.0.2.200:9104/metrics
              v
Group 4 (after the scrape)          metric_relabel_configs can edit these
  __name__ = mysql_up
  __name__ = go_threads ...
              |
              v
Group 5 (Prometheus writes these)
  up{job="mysql", instance="10.0.2.200:9104"}   1
  scrape_duration_seconds, scrape_samples_scraped ...
```

### 13.7 Quick reference

| Question | Answer |
|---|---|
| Which labels build the request? | Group 1: `__scheme__`, `__address__`, `__metrics_path__`, `__scrape_interval__`, `__scrape_timeout__`, `__param_*` |
| Where do `__meta_*` labels come from? | Service discovery. Copy them to normal labels to keep them |
| Which labels does Prometheus add itself? | `job` (from `job_name`) and `instance` (from `__address__`) |
| When does `__name__` exist? | Only after the scrape, so use `metric_relabel_configs` |
| Which metrics does Prometheus create for every target? | `up` and the `scrape_*` metrics |
| What does `up == 0` mean? | Prometheus could not scrape that target |
| Does `up == 1` mean the app is healthy? | No, only that the scrape worked |

---

## References

- Prometheus docs: Configuration, `ec2_sd_config`, `relabel_config`, and the article "Life of a Label".
- `promtool check config`, and the Prometheus UI pages Service Discovery and Targets.
- This repo: `README.md` (section "Tags for EC2 service discovery") and `terraform.tfvars.example`.
