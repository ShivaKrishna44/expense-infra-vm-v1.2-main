# Local values for this stack. git-ignored (see .gitignore).

# Existing Route53 PUBLIC hosted zone. The stack creates in it:
#   expense.<domain>                         -> ALB (the app)
#   frontend.<domain>, backend.<domain>,
#   mysql.<domain>                           -> private IPs (VM-to-VM traffic)
# Change this if the course domain is a different zone.
domain_name = "vosukula.online"

# Your public IP, /32. Re-check if your IP changes:
#   curl -s https://checkip.amazonaws.com
admin_cidr = "49.204.24.94/32"

# Extra CIDRs that may scrape the exporter ports (admin_cidr and the VPC are
# always allowed). E.g. a Prometheus server outside this VPC: ["198.51.100.7/32"]
#monitoring_cidrs = []
monitoring_cidrs = ["100.58.121.68/32"]

mysql_repo_url    = "https://github.com/ShivaKrishna44/expense-mysql-v1-main.git"
backend_repo_url  = "https://github.com/ShivaKrishna44/expense-backend-v1-main.git"
frontend_repo_url = "https://github.com/ShivaKrishna44/expense-frontend-v1-main.git"

# Git branch to deploy.
mysql_repo_ref    = "main"
backend_repo_ref  = "main"
frontend_repo_ref = "main"

aws_region   = "us-east-1"
app_hostname = "expense"

# SSH login of the course AMI (password-based, practice only).
ssh_user     = "ec2-user"
ssh_password = "DevOps321"

# Extra backend env vars, written as-is into /etc/expense/backend.env.
backend_extra_env = {}
# backend_extra_env = {
#   ENABLE_DEBUG_API = "true"
#   DEBUG_TOKEN      = "change-me-please"
# }
frontend_instance_type   = "t2.micro"
backend_instance_type    = "t2.micro"
mysql_instance_type      = "t2.micro"
monitoring_instance_type = "t2.micro"
