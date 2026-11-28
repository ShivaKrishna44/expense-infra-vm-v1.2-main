# Service Discovery and Relabeling in Prometheus

How Prometheus finds its targets automatically, and how `relabel_configs` shape what it scrapes. It is written for the `expense-infra-vm-v1.2` stack: four EC2 VMs tagged for discovery, and a Prometheus VM that starts with a default config and no scrape jobs.

Status: the config examples were written from the Prometheus documentation and this stack's README. They have not been run against your deployment. Validate each change with `promtool check config` and look at the Targets page before trusting it.

## Contents

1. [Why service discovery](#1-why-service-discovery)
2. [How a scrape target is built](#2-how-a-scrape-target-is-built)
3. [EC2 service discovery](#3-ec2-service-discovery)
4. [Relabeling basics](#4-relabeling-basics)
5. [The four relabeling stages](#5-the-four-relabeling-stages)
6. [Relabel actions](#6-relabel-actions)
7. [Worked config for this stack](#7-worked-config-for-this-stack)
8. [Other discovery methods](#8-other-discovery-methods)
9. [Hands-on labs](#9-hands-on-labs)
10. [Debugging](#10-debugging)
11. [Common mistakes](#11-common-mistakes)
12. [Interview cheat sheet](#12-interview-cheat-sheet)

---

## 1. Why service discovery

With `static_configs` you type every IP into `prometheus.yml`:

```yaml
- targets: ["10.0.1.25:9100"]
```

That breaks when a VM is replaced, because the private IP changes. In this stack, `terraform apply -replace=aws_instance.backend` gives the backend a new IP. A static config keeps scraping the old one, and the target shows as down.

Service discovery (SD) asks a source of truth for the current list instead. For EC2, that source is the EC2 API. Prometheus re-reads it on a schedule, adds new instances and drops terminated ones, with no edit or restart.

| | Static config | Service discovery |
|---|---|---|
| New VM | Edit the file and reload | Appears at the next refresh |
| Replaced VM (new IP) | Target goes down until you edit | Follows automatically |
| Terminated VM | Stays as a dead target | Disappears |
| Setup effort | None | IAM permission and tags |
| Good for | A few fixed hosts, local labs | Cloud fleets, autoscaling |

---

## 2. How a scrape target is built

Every target goes through this pipeline:

```
Discovery source (EC2 API, DNS, file, Kubernetes ...)
        |
        |  raw targets with many __meta_* labels
        v
relabel_configs      <- you choose WHICH targets to scrape and HOW to label them
        |
        |  final target: __address__, __scheme__, __metrics_path__, job, instance, your labels
        v
scrape (HTTP GET <scheme>://<__address__><__metrics_path__>)
        |
        v
metric_relabel_configs   <- you filter or rewrite the SCRAPED samples
        |
        v
stored in the TSDB
```

Key points:
- Discovery attaches many `__meta_*` labels to each target. They exist only during relabeling and are **removed afterward**. To keep a value, copy it into a normal label.
- Labels that start with `__` are internal. After relabeling, Prometheus drops any that remain, except the special ones it reads (`__address__`, `__scheme__`, `__metrics_path__`, `__param_<name>`).
- If `instance` is not set during relabeling, it defaults to the final `__address__` (for example `10.0.1.25:9100`).
- If `job` is not set, it is the `job_name`.

---

## 3. EC2 service discovery

### 3.1 What this stack gives you

Terraform already prepares the AWS side:
- Every instance has the tags `Monitoring`, `Project`, `Tier`, `Component` and `Name`.
- The Prometheus VM has an instance role `expense-prometheus` allowing `ec2:DescribeInstances` and `ec2:DescribeAvailabilityZones`, so `prometheus.yml` needs **no credentials**.
- Exporter ports are open from the VPC CIDR, so scraping the private IP works.

| Instance | `Monitoring` | `Project` | `Tier` | `Component` |
|---|---|---|---|---|
| `expense-mysql` | `true` | `expense` | `db` | `mysql` |
| `expense-backend` | `true` | `expense` | `backend` | `expense-service` |
| `expense-frontend` | `true` | `expense` | `frontend` | `nginx` |
| `expense-monitoring` | `true` | `expense` | `monitoring` | `prometheus` |

### 3.2 Minimal config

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

Fields:

| Field | Meaning |
|---|---|
| `region` | AWS region. Must match the stack's `aws_region`. |
| `port` | Port appended to the private IP. The default is 80, which is almost never what you want. |
| `refresh_interval` | How often the EC2 API is queried. Default 60s. |
| `filters` | **Server-side** filter sent to EC2. Only matching instances come back. |
| credentials | Omit them. The SDK uses the instance role from instance metadata. |

One SD config yields **one target per instance, on one port**. A VM with two exporters (mysql runs 9100 and 9104) needs two jobs or two SD configs.

### 3.3 Server-side filters vs relabel `keep`

| | `filters` in `ec2_sd_configs` | `relabel_configs` with `keep` |
|---|---|---|
| Where it runs | In the EC2 API call | In Prometheus, after discovery |
| Effect | Fewer instances returned, so less API traffic | All instances are fetched, then dropped |
| Can use regex | No, exact values only | Yes |
| Shows dropped targets in the UI | No | Yes, under "Dropped" in Service Discovery |

Use `filters` for coarse selection (`Monitoring=true`). Use relabeling for finer rules (`Tier` matches `frontend|backend`). Filters hide targets, so when something is missing, the Service Discovery page cannot tell you why. Relabel drops are visible.

### 3.4 Meta labels EC2 provides

| Label | Example value |
|---|---|
| `__meta_ec2_instance_id` | `i-0abc123...` |
| `__meta_ec2_instance_type` | `t3.micro` |
| `__meta_ec2_instance_state` | `running` |
| `__meta_ec2_private_ip` | `10.0.1.25` |
| `__meta_ec2_public_ip` | `54.x.x.x` |
| `__meta_ec2_private_dns_name` | `ip-10-0-1-25.ec2.internal` |
| `__meta_ec2_availability_zone` | `us-east-1a` |
| `__meta_ec2_subnet_id`, `__meta_ec2_vpc_id` | `subnet-...`, `vpc-...` |
| `__meta_ec2_ami`, `__meta_ec2_architecture` | AMI ID, `x86_64` |
| `__meta_ec2_tag_<key>` | `__meta_ec2_tag_Tier` = `db` |

Tag-to-label rules:
- Tag keys are **case-sensitive**: `Tier` gives `__meta_ec2_tag_Tier`, not `..._tier`.
- Characters in a tag key that are not letters, digits or underscores become underscores, so a tag `aws:cloudformation:stack` becomes `__meta_ec2_tag_aws_cloudformation_stack`.

The authoritative list is in the Prometheus docs under `ec2_sd_config`.

---

## 4. Relabeling basics

A relabel rule is a small transform on a target's label set. Rules run **in order**, and each sees the result of the previous one.

```yaml
- source_labels: [__meta_ec2_tag_Tier]   # read these labels
  separator: ";"                         # join several values with this (default ";")
  regex: "(.*)"                          # matched against the joined string (default "(.*)")
  target_label: tier                     # write here (for replace)
  replacement: "$1"                      # what to write (default "$1")
  action: replace                        # default action
```

Rules to memorize:
1. **The regex is fully anchored.** `regex: db` means `^db$`. To match part of a string, use `.*db.*`.
2. `source_labels` values are joined with `separator`, then matched. With two labels, the string looks like `value1;value2`.
3. A **missing label** counts as an empty string.
4. `$1`, `$2` refer to regex capture groups. The `replace` action does nothing if the regex does not match.
5. Setting `target_label` to an empty result **deletes** that label.

Defaults at a glance:

| Field | Default |
|---|---|
| `action` | `replace` |
| `regex` | `(.*)` |
| `replacement` | `$1` |
| `separator` | `;` |

---

## 5. The four relabeling stages

People mix these up. Same syntax, different input.

| Setting | Runs on | When | Typical use |
|---|---|---|---|
| `relabel_configs` | The **target** and its meta labels | Before the scrape | Select targets, set `job`, `instance`, port, path, extra labels |
| `metric_relabel_configs` | Each **scraped sample** | After the scrape, before storage | Drop noisy metrics, remove or rename labels |
| `alert_relabel_configs` (under `alerting:`) | Alerts | Before sending to Alertmanager | Drop or add labels on alerts, such as an `env` label |
| `write_relabel_configs` (under `remote_write`) | Samples | Before remote write | Send only chosen metrics to long-term storage |

Rule of thumb: if the answer depends on **where the target lives** (tags, IP, zone), use `relabel_configs`. If it depends on **the metric name or its labels**, use `metric_relabel_configs`.

---

## 6. Relabel actions

| Action | What it does | Example |
|---|---|---|
| `replace` | Writes `replacement` into `target_label` when the regex matches | Copy the `Tier` tag to a `tier` label |
| `keep` | Keeps targets whose joined source labels match the regex, drops the rest | Keep only `Tier=db` |
| `drop` | Drops targets whose joined source labels match the regex | Drop the monitoring VM |
| `keepequal` / `dropequal` | Keep or drop when the source label equals `target_label` | Rarely used |
| `labelmap` | Copies every label whose **name** matches the regex to a new label name built from `replacement` | Turn all `__meta_ec2_tag_*` into normal labels |
| `labeldrop` | Removes labels whose **name** matches the regex | Remove noisy labels |
| `labelkeep` | Keeps only labels whose **name** matches the regex | Strict allow-list of labels |
| `hashmod` | Sets `target_label` to a hash of the source labels modulo `modulus` | Shard targets across several Prometheus servers |
| `lowercase` / `uppercase` | Converts the joined source label value and writes it to `target_label` | Normalize values |

Examples:

```yaml
# Copy a tag to a label (replace)
- source_labels: [__meta_ec2_tag_Tier]
  target_label: tier

# Keep only the db tier (keep)
- source_labels: [__meta_ec2_tag_Tier]
  regex: db
  action: keep

# Drop the monitoring VM (drop)
- source_labels: [__meta_ec2_tag_Tier]
  regex: monitoring
  action: drop

# Copy ALL tags to labels: __meta_ec2_tag_Tier -> ec2_tag_Tier (labelmap)
- regex: __meta_ec2_tag_(.+)
  replacement: ec2_tag_$1
  action: labelmap

# Use the Name tag as the instance label (replace)
- source_labels: [__meta_ec2_tag_Name]
  target_label: instance
```

### Rewriting the address

Prometheus connects to `__address__`. Rewrite it to change the host or port:

```yaml
# Use the private IP and a fixed port (what ec2_sd_configs already does with `port:`)
- source_labels: [__meta_ec2_private_ip]
  replacement: "$1:9104"
  target_label: __address__

# Keep the host, swap the port
- source_labels: [__address__]
  regex: "([^:]+)(?::\\d+)?"
  replacement: "$1:9113"
  target_label: __address__
```

The second rule is the standard way to point one discovered host list at a different exporter port.

### Special labels Prometheus reads

| Label | Controls |
|---|---|
| `__address__` | `host:port` to scrape |
| `__scheme__` | `http` or `https` |
| `__metrics_path__` | Path, default `/metrics` |
| `__param_<name>` | URL query parameter `?<name>=...` |
| `job`, `instance` | Identity labels on every series |

---

## 7. Worked config for this stack

Write this on the monitoring VM at `/etc/prometheus/prometheus.yml`. It replaces the default config, so keep a copy somewhere else. Per the README, a replaced monitoring VM starts from the default again.

Design:
- A shared set of rules gives every target the same labels: `instance` from the `Name` tag, plus `tier` and `component`.
- Each exporter port gets its own job, restricted to the tiers that run that exporter.
- The 4 jobs below cover node (all 4 VMs), nginx, backend, and mysql, plus Prometheus itself.

```yaml
global:
  scrape_interval: 15s
  evaluation_interval: 15s

scrape_configs:
  # Prometheus scrapes itself
  - job_name: "prometheus"
    static_configs:
      - targets: ["localhost:9090"]

  # node_exporter: every tagged VM, port 9100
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

  # mysqld_exporter: only the db tier, port 9104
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

  # NGINX exporter: only the frontend tier, port 9113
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

  # Backend app metrics: only the backend tier, port 9101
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
- The monitoring VM also runs `node_exporter`, and the `node` job picks it up through its tag. That is intended, so Prometheus's own host is monitored.
- If you change `METRICS_PORT` in `backend_extra_env`, change the `backend` job's `port` to match.
- `instance` comes from the `Name` tag (`expense-mysql`), so dashboards show readable names and survive a VM replacement. The `job` label tells you which exporter it was.
- Because `instance` is a name and not `ip:port`, two jobs on the same VM have the same `instance` value. That is fine, since `job` differs. It would not be fine if two targets in the **same job** shared a `Name` tag, because their series would collide. Here each Name is unique.

### Optional: drop noisy metrics after scraping

```yaml
  - job_name: "node"
    # ...
    metric_relabel_configs:
      # drop Go runtime metrics from the exporter
      - source_labels: [__name__]
        regex: "go_.*"
        action: drop
```

Check the result before dropping anything you may later need for an alert or dashboard.

### Apply and reload

```bash
sudo vi /etc/prometheus/prometheus.yml
promtool check config /etc/prometheus/prometheus.yml
sudo systemctl reload prometheus      # SIGHUP, re-reads the config, no restart
```

Open `http://<PROMETHEUS_PUBLIC_IP>:9090/targets` (use `http://`, not `https://`). Expect **8 targets up** from your three exporters plus `node`: node x4, mysql x1, nginx x1, backend x1, prometheus x1. That adds up to 8, not the 7 in the older manual runbook, because this stack also has the monitoring VM.

---

## 8. Other discovery methods

| Method | Config key | Use it when |
|---|---|---|
| Static | `static_configs` | A few fixed hosts, local labs, Prometheus itself |
| EC2 | `ec2_sd_configs` | VMs on AWS (this stack) |
| File | `file_sd_configs` | Any source you can script. A JSON or YAML file that Prometheus watches. Terraform, Ansible or a cron job can write it |
| DNS | `dns_sd_configs` | Targets behind DNS A, AAAA or SRV records |
| Kubernetes | `kubernetes_sd_configs` | Pods, services, nodes on EKS or any cluster |
| Consul | `consul_sd_configs` | Services registered in Consul |
| HTTP | `http_sd_configs` | An internal API returns the target list |

### DNS SD against this stack's Route53 records

Terraform creates `frontend.<domain>`, `backend.<domain>` and `mysql.<domain>` as A records pointing to private IPs. Prometheus sits in the same VPC, so it can resolve them:

```yaml
  - job_name: "mysql-dns"
    dns_sd_configs:
      - names: ["mysql.vosukula.online"]
        type: A
        port: 9104
```

It works, but it is weaker than EC2 SD for this stack:
- It only knows the IP. There are no tags, tier or instance ID labels.
- The records belong to the stack and only exist for the three app tiers.

### File SD example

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

### Kubernetes SD (you run EKS)

The idea is the same. `kubernetes_sd_configs` with `role: pod` gives labels such as `__meta_kubernetes_pod_name` and `__meta_kubernetes_pod_annotation_prometheus_io_scrape`. The common pattern keeps only pods annotated `prometheus.io/scrape: "true"`. With `kube-prometheus-stack` you usually use `ServiceMonitor` and `PodMonitor` objects. The operator turns them into the same SD and relabel config.

---

## 9. Hands-on labs

Prerequisite: the stack is applied, so four tagged VMs and a Prometheus VM exist. Costs: the ALB and four `t3.micro` instances bill hourly. Run `terraform destroy` at the end of the day.

### Lab 1: See what discovery returns before you scrape anything

1. SSH to the monitoring VM (`terraform output ssh_commands`).
2. Add only the minimal `node` job from section 3.2 and reload.
3. Open the UI: **Status > Service Discovery**.
4. Click the `node` job and expand a target. You should see the full `__meta_ec2_*` label set, including `__meta_ec2_tag_Tier`.

Expected: four discovered targets, one per VM.

### Lab 2: Use relabeling to rename and tag targets

1. Add the `relabel_configs` from the worked config to the `node` job.
2. Run `promtool check config`, then reload.
3. Open **Status > Targets** and look at the labels column.

Expected: `instance="expense-mysql"`, `tier="db"`, `component="mysql"` and so on, instead of `10.0.x.x:9100`.

Query in the UI:

```promql
up{job="node"}
node_load1{tier="backend"}
```

### Lab 3: Select a subset with `keep`

1. Add the `mysql` job from section 7, which has the `keep` rule.
2. Reload and open Service Discovery.

Expected: the `mysql` job lists all four VMs under **discovered**, but only `expense-mysql` is **active**. The other three are under **dropped**, which is how you check that your regex works.

### Lab 4: Replace a VM and watch it follow

1. From your Terraform folder: `terraform apply -replace=aws_instance.backend`.
2. Watch `http://<PROMETHEUS_PUBLIC_IP>:9090/targets` for the `backend` job.

Expected: the old target goes down or disappears, then the new instance appears within about a refresh interval (60 s). You did not edit `prometheus.yml`. Counters on the new VM restart at 0, and `rate()` handles this as a counter reset.

### Lab 5: Break and fix it on purpose

Pick one and see the symptom:

| Break | Symptom |
|---|---|
| Change a regex from `db` to `DB` | `mysql` job has zero targets. Dropped list shows all four. |
| Misspell `tag:Monitoring` as `tag:monitoring` | No targets at all (tag keys are case-sensitive). |
| Remove the `port:` field | Targets scrape port 80 and fail with connection refused or wrong content. |
| Change `region` to another region | No instances discovered. Log shows no error, just an empty list. |

### Lab 6: Drop a metric with `metric_relabel_configs`

1. Query `count({job="node", __name__=~"go_.*"})`. Note the number.
2. Add the `metric_relabel_configs` drop rule from section 7, reload, wait a minute or two.
3. Query again.

Expected: no new `go_*` samples are stored. Old samples remain until they age out of retention.

### Lab 7: Query the same data over the API

```bash
curl -s http://localhost:9090/api/v1/targets | jq '.data.activeTargets[] | {job: .labels.job, instance: .labels.instance, health, scrapeUrl}'
curl -s http://localhost:9090/api/v1/targets | jq '.data.droppedTargets | length'
```

---

## 10. Debugging

Work through this order:

| Step | Check | Tells you |
|---|---|---|
| 1 | `promtool check config /etc/prometheus/prometheus.yml` | YAML or field errors |
| 2 | **Status > Service Discovery** | What discovery returned, with labels **before** relabeling, and which targets were dropped |
| 3 | **Status > Targets** | Final targets, scrape URL, last error, scrape duration |
| 4 | `journalctl -u prometheus -n 50` | AWS errors such as `UnauthorizedOperation` |
| 5 | `curl http://<private-ip>:<port>/metrics` from the Prometheus VM | Whether the exporter itself answers |
| 6 | `curl http://169.254.169.254/latest/meta-data/iam/security-credentials/` | Whether the instance role is attached (may need an IMDSv2 token on hardened instances) |

| Symptom | Likely cause |
|---|---|
| Service Discovery page is empty | Wrong `region`, no instances matching `filters`, or the role is not attached |
| `UnauthorizedOperation` in the log | The instance profile is missing or lacks `ec2:DescribeInstances` |
| Targets discovered but all dropped | A `keep` or `drop` regex does not match. Remember it is anchored. |
| Targets up but labels look wrong | A relabel rule ran in the wrong order. Later rules see earlier results. |
| Targets show `context deadline exceeded` | Security group blocks the port, or you scrape a public IP when you should use the private one |
| `connection refused` | Exporter service not running on that VM (`systemctl status <name>`) |
| A VM is missing | Its `Monitoring` tag is not `true`, or its state is not `running` |
| Config reload did nothing | Syntax error, so Prometheus kept the old config. Check the log and `promtool`. |
| Duplicate series or flapping values | Two targets in one job ended up with the same labels, such as a duplicate `Name` tag |

---

## 11. Common mistakes

1. **Forgetting the regex is anchored.** `regex: front` does not match `frontend`. Use `front.*`.
2. **Reading a meta label after it is gone.** `__meta_*` labels exist only during relabeling. Copy what you need into a real label first.
3. **Missing `port:` in `ec2_sd_configs`.** The default is 80.
4. **Wrong tag case.** `__meta_ec2_tag_tier` does not exist. The tag is `Tier`.
5. **Mixing up the two relabel blocks.** `relabel_configs` cannot see a metric name. `metric_relabel_configs` cannot see EC2 tags.
6. **Using `drop` where you meant `keep`**, or the reverse. `keep` with a regex that matches nothing drops everything.
7. **High-cardinality labels.** Mapping every tag or something like a request ID into a label creates a new series for each value. Keep labels few and low-cardinality.
8. **Using a public IP across a VPC when SD gives private IPs.** In this stack Prometheus is in the same VPC, so private IPs work. If you move Prometheus elsewhere, set `__address__` from `__meta_ec2_public_ip` and open the exporter ports to its IP via `monitoring_cidrs`.
9. **Dropping metrics you need.** Dropped samples are gone. Check dashboards and alert rules first.
10. **Losing the config.** A replaced monitoring VM starts from the default config. Keep `prometheus.yml` in git.

---

## 12. Interview cheat sheet

- **What is service discovery in Prometheus?** Prometheus asks a source of truth (EC2 API, Kubernetes API, DNS, a file) for the target list and refreshes it on a schedule, so targets come and go without config edits.
- **`relabel_configs` vs `metric_relabel_configs`?** The first runs on targets before the scrape and decides what to scrape and with which labels. The second runs on scraped samples before storage and filters or rewrites metrics.
- **What happens to `__meta_*` labels?** They are available during relabeling only and are removed after. Copy what you need to a normal label.
- **What does `keep` do?** Keeps targets whose source labels match the regex and drops the rest.
- **What is the default `instance` label?** The final `__address__` (`host:port`), unless you set it.
- **Why is my regex not matching?** It is fully anchored, so it must match the whole value.
- **Filters or relabeling for EC2?** Filters for coarse server-side selection and fewer API calls. Relabeling for regex logic and visible dropped targets.
- **How does Prometheus authenticate to EC2?** Through the instance role, with `ec2:DescribeInstances`. No keys in the config.
- **How do you scale scraping across several Prometheus servers?** `hashmod` on a stable label, then `keep` where the hash equals the server's shard number. Or use Thanos or Mimir.
- **How does this compare to Kubernetes?** The idea is identical. `kubernetes_sd_configs` or `ServiceMonitor` objects replace `ec2_sd_configs`, and annotations or labels replace tags.

---

## References

- Prometheus docs: Configuration, `ec2_sd_config`, `relabel_config`, and the article "Life of a Label".
- `promtool check config`, and the Prometheus UI pages Service Discovery and Targets.
- This repo: `README.md` (section "Tags for EC2 service discovery") and `terraform.tfvars.example`.
