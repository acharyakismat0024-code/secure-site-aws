# secure-site: a private web app on AWS, built with Terraform

A static site with a contact form. The form posts to a serverless backend that
stores messages in DynamoDB. The whole thing is locked to an IP allow-list by
AWS WAF, deployed per environment (dev, prod) by GitHub Actions.

```
browser ──► CloudFront ──► WAF (block all, allow listed IPs)
               │
               ├── /*          ──► S3 bucket (private, Origin Access Control)
               │
               └── /api/*      ──► API Gateway (HTTP API) ──► Lambda ──► DynamoDB
                                   + secret header           (Python)    (KMS-encrypted)
```

- **One entry point.** CloudFront serves the site and the API, so the WAF
  covers both and the browser never needs CORS.
- **No way around the firewall.** The S3 bucket only lets this CloudFront
  distribution read it. API Gateway has a public URL, but CloudFront adds a
  secret header (kept in Secrets Manager) and the Lambda refuses any request
  without it.
- **Least-privilege IAM.** The Lambda can `PutItem` on one table, read one
  secret and write its own logs. Nothing else.
- **Encryption with your own key.** DynamoDB and the secret use a customer
  managed KMS key with rotation on.

## Layout

```
modules/
  static-site/        S3 bucket, CloudFront, OAC, /api/* routing, security headers
  waf-ip-allowlist/   WAF web ACL + IP set (created in us-east-1)
  contact-api/        API Gateway, Lambda + IAM role, DynamoDB, KMS key, secret, logs
envs/
  dev/  prod/         same code, different terraform.tfvars; separate state files
bootstrap/            one-off: state bucket + GitHub OIDC roles
lambda/contact_form/  app.py (handler) and test_app.py (unit tests)
site/                 index.html, app.js, style.css
.github/workflows/    terraform.yml (checks, plan, deploy) + deploy.yml (reusable)
deploy.ps1            run an environment from your own machine
```

## Environments

| Setting | dev | prod |
|---|---|---|
| DynamoDB deletion protection | off | on |
| Point-in-time recovery (backups) | off | on |
| Log retention | 7 days | 90 days |
| KMS key deletion window | 7 days | 30 days |
| Secret recovery window | none | 7 days |
| Deployed by the pipeline | on every merge to `main` | manual run + approval |

Each environment has its own state file (`envs/<env>/terraform.tfstate` in the
state bucket), its own resources (`secure-site-<env>-*`) and its own deploy role.
`bootstrap/` keeps its state in the same bucket (`bootstrap/terraform.tfstate`),
so no state lives only on one PC.

## Deploy from your machine

Needs Terraform 1.11+ and the AWS CLI (`winget install Hashicorp.Terraform`,
`winget install Amazon.AWSCLI`). The script signs you in with `aws login` if
needed. On a new account it creates the state bucket: that first run has to
keep bootstrap's state locally (the bucket doesn't exist yet), then moves it into
the bucket. On a new PC it finds the existing bucket.

```powershell
.\deploy.ps1 dev              # plan, confirm, apply, clear the CloudFront cache
.\deploy.ps1 dev -PlanOnly    # see what would change
.\deploy.ps1 dev -Destroy     # tear dev down
```

If Windows refuses to run scripts, use
`powershell -ExecutionPolicy Bypass -File .\deploy.ps1 dev`.

Locally the allow-list is your current public IP. To pin it, create
`envs/dev/local.auto.tfvars` (git-ignored) with `allowed_ips = ["203.0.113.10"]`.

## CI/CD (GitHub Actions)

| Trigger | What runs |
|---|---|
| Pull request to `main` | fmt check, validate, Lambda unit tests, then a read-only `terraform plan` for dev and prod, shown in the job summary |
| Merge to `main` | checks, then deploy **dev**, clear the cache, and a smoke test that the site returns 403 to the GitHub runner (proving the internet is blocked) |
| Actions → Terraform → Run workflow → `prod` | checks, then deploy **prod**, after a reviewer approves |

GitHub logs in to AWS with **OIDC**: no AWS keys are stored in GitHub. Each job
gets a short-lived token, and AWS only hands out a role if the token comes from
this repo and the right GitHub environment:

| Role | Who can use it | What it can do |
|---|---|---|
| `secure-site-github-plan` | pull requests | read-only (but can't read the messages table) |
| `secure-site-github-deploy-dev` | jobs in the `dev` environment | manage `secure-site-dev-*` resources and the dev state file only |
| `secure-site-github-deploy-prod` | jobs in the `prod` environment | manage `secure-site-prod-*` resources and the prod state file only |

### One-time setup

1. Create an empty GitHub repo and push this project to it.
2. Put your repo in `bootstrap/terraform.tfvars`: `github_repo = "<your-user>/<repo>"`
   and `github_repo_ids = { owner = <owner.id>, repo = <id> }`, both numbers from
   `https://api.github.com/repos/<your-user>/<repo>`. GitHub puts these IDs in each
   job's token, so a deleted and re-created repo with the same name can't deploy.
   Then create the OIDC provider and roles (after `.\deploy.ps1 dev` has made
   the state bucket):
   ```powershell
   cd bootstrap
   terraform init -backend-config=../envs/backend.hcl
   terraform apply
   ```
3. In the repo's **Settings → Secrets and variables → Actions**:
   - Secret `AWS_ACCOUNT_ID`: your 12-digit account ID (`terraform output account_id` in `bootstrap/`).
     A secret rather than a variable, so GitHub hides it in the public logs.
   - Secret `ALLOWED_IPS`: the IPs to allow, as a JSON list, e.g. `["203.0.113.10/32"]`
4. In **Settings → Environments**, create `dev` and `prod`. On `prod`, add
   yourself under **Required reviewers**.

## Tests

```powershell
python -m unittest discover -s lambda/contact_form -v   # 11 unit tests, no AWS needed
```

The deploy job also smoke-tests the live site after every deploy.

## Cost (per running environment, us-east-1)

| Item | Monthly |
|---|---|
| WAF web ACL + 1 rule | $6 |
| KMS customer managed key | $1 |
| Secrets Manager secret | $0.40 |
| CloudFront, S3, API Gateway, Lambda, DynamoDB at this size | cents / free tier |
| **Total** | **about $7.50**, billed by the hour |

## Tear down

```powershell
.\deploy.ps1 dev -Destroy
```

For prod, set `deletion_protection = false` in `envs/prod/terraform.tfvars` and
apply first.

The state bucket and GitHub roles go last, after every environment is gone.
Bootstrap's state is inside the bucket it would delete, so bring it back to
this PC first:

```powershell
cd bootstrap
terraform init -backend-config=../envs/backend.hcl   # connect to the state in S3
@'
terraform {
  backend "local" {}
}
'@ | Set-Content backend_override.tf
terraform init -migrate-state -force-copy            # copy it to this PC
terraform destroy
Remove-Item backend_override.tf, terraform.tfstate*
```
