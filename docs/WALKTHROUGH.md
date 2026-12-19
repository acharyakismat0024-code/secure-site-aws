# Walkthrough: how this project works

A plain-language tour of the project: how a message travels through it, why
each piece is there, and the design decisions behind it. Open each file it
mentions as you read.

## 1. What happens when someone sends the form

1. The browser loads the page from **CloudFront**. CloudFront first asks
   **WAF**: is this IP on the allow-list? If not, WAF answers 403 and
   nothing else runs.
2. The page (`site/app.js`) sends the form as JSON to `/api/contact`, the
   **same address as the page**. Because it's the same origin, the browser
   doesn't need CORS.
3. CloudFront sees the path starts with `/api/` and forwards the request to
   **API Gateway** instead of S3 (`ordered_cache_behavior` in
   `modules/static-site/main.tf`). It adds a secret header,
   `x-origin-verify`, on the way.
4. API Gateway calls the **Lambda** (`lambda/contact_form/app.py`).
5. The Lambda:
   - compares the secret header with the value in **Secrets Manager**, and
     returns 403 if they don't match
   - checks the JSON and validates name, email and message
   - drops the message quietly if the hidden spam-trap field is filled
   - saves it to **DynamoDB** with a random id and a timestamp
   - returns 201, or 400 with a message for each field that's wrong
6. The page shows "Thanks" or the field errors.

## 2. Why each piece is there

| Piece | Why |
|---|---|
| CloudFront in front of the API | One firewall for everything; HTTPS; no CORS |
| Secret header + Secrets Manager | API Gateway has a public URL. Without the header check, someone could call it directly and skip the WAF |
| `hmac.compare_digest` | Compares the secret in constant time, so the answer time doesn't leak how much of a guess was right |
| KMS customer managed key | You control the key (rotation, who can use it, deletion window), not AWS |
| `kms:ViaService` condition | The Lambda can use the key **only through** DynamoDB and Secrets Manager, never call KMS directly |
| API Gateway throttling | Caps requests per second so a stuck script can't run up a bill |
| Log groups created by Terraform | Retention is set (logs don't pile up forever), and the Lambda only gets permission for its own log group |
| Only the message id is logged | Name, email and message are personal data |
| IPv6 off on CloudFront | The allow-list is IPv4; a dual-stack browser could otherwise arrive by IPv6 and be blocked |

## 3. Modules and environments

- **Modules** (`modules/`) are reusable building blocks. Each takes inputs
  (variables), creates resources, and returns outputs.
- **Environments** (`envs/dev`, `envs/prod`) are the "root" configurations that
  call the modules. They have the **same code** and differ only in
  `terraform.tfvars` (backups, deletion protection, log retention).
- Each environment has its **own state file** in the S3 state bucket
  (`envs/dev/terraform.tfstate`, `envs/prod/terraform.tfstate`). Breaking dev
  can't touch prod's state.
- `bootstrap/` (the state bucket and GitHub roles) keeps its state there too,
  in `bootstrap/terraform.tfstate`. Its very first run can't, because the
  bucket doesn't exist yet, so `deploy.ps1` starts it with local state and moves
  it into the bucket straight after. Nothing important lives only on one PC.
- Resource names include the environment, e.g. `secure-site-dev-contact`, so
  both can live in one AWS account side by side.

## 4. The pipeline

- **Pull request:** format check, `terraform validate`, the Python unit
  tests, then a read-only `terraform plan` for dev and prod. Reviewers see
  exactly what would change before merging.
- **Merge to main:** deploys dev automatically, clears the CloudFront cache,
  then runs a smoke test from the GitHub runner. The runner isn't on the
  allow-list, so a **403 means the firewall works**.
- **Prod:** only when someone clicks "Run workflow" and picks prod, and a
  reviewer approves (GitHub environment protection).

**OIDC instead of AWS keys.** GitHub gives each job a short-lived signed
token. AWS trusts GitHub's token issuer and checks the token's `sub` claim,
e.g. `repo:<owner>@<owner-id>/secure-site-aws@<repo-id>:environment:prod`.
Only then does it hand out the prod deploy role, for about an hour. There are
no long-lived keys that could leak.

The numeric IDs matter. If the repo were deleted and someone re-created one with
the same name, it would get a new ID, and AWS would refuse it. The first
pipeline run failed on exactly this: the roles expected the plain
`repo:owner/name` format, while GitHub sent the ID format. CloudTrail showed
the exact `sub` GitHub sent, and the trust policy was changed to match it.

## 5. IAM, role by role

| Role | Can do | Can't do |
|---|---|---|
| Lambda | `PutItem` on one table, `GetSecretValue` on one secret, use the key via DynamoDB/Secrets Manager, write its own logs | read messages, touch any other table, secret or log group |
| GitHub plan | read-only across the account | read the messages table (explicit Deny), write anything |
| GitHub deploy-dev | manage `secure-site-dev-*` resources and the dev state file | touch prod resources or prod state, create roles with other names, pass roles to anything but Lambda |
| GitHub deploy-prod | the same, for prod | touch dev |

The honest weak spot: CloudFront, WAF, API Gateway and KMS key ARNs are random
IDs, so the deploy roles can't be limited by name for those. KMS is limited by
the `Environment` tag instead; the other three are `*`. The next step would be a
**permissions boundary** on the roles the pipeline creates.

## 6. Common questions

**Why DynamoDB and not RDS?**
A contact form is simple key-value writes. DynamoDB is serverless (no VPC, no
patching), costs cents at this size, and Lambda talks to it over HTTPS. RDS
would need a VPC and Lambda inside it, and costs about $15+/month idle. With RDS
I'd put the password in Secrets Manager with rotation.

**How does the Lambda know the request came through CloudFront?**
CloudFront adds a secret header to every `/api/*` request. The value is
generated by Terraform, stored in Secrets Manager (KMS-encrypted), and the
Lambda compares it in constant time.

**Where are the secrets?**
The origin secret is in Secrets Manager. It's also in the Terraform state,
because CloudFront needs the value; the state bucket is private, encrypted,
versioned and HTTPS-only. There are no AWS keys anywhere: locally it's
`aws login`, in CI it's OIDC.

**How would you add a third environment?**
Copy `envs/dev` to `envs/staging`, change the state `key` and `environment` in
`terraform.tfvars`, and add a deploy role for it in `bootstrap/github.tf`.

**How do you test it?**
11 unit tests for the Lambda with DynamoDB and Secrets Manager mocked (they run
in CI), `terraform validate`/`fmt` in CI, and a smoke test after every deploy.
Manually: a POST through CloudFront returns 201 and the item appears in
DynamoDB; a direct POST to API Gateway returns 403.

**Did anything break?**
Yes. On the first deploy, the first real message returned 500. The Lambda logs
showed a **timeout**, not a code error. At 128 MB, Lambda gets a small slice of
CPU, and loading the AWS SDK on a cold start took about 4 of the 5 seconds
allowed. The fix had three parts:
- 256 MB of memory, since CPU scales with memory.
- Import `boto3` at the top of the file. The load then happens while the
  container starts, outside the request's time limit.
- A 10 s timeout.

After that, a cold start took about 3 s end to end, and warm requests under 1 s.
The lesson: the unit tests mock AWS, so only a test against the real
deployment could catch this.

**What would you improve next?**
A custom domain with an ACM certificate, WAF logging, a permissions boundary
for pipeline-created roles, CloudWatch alarms on Lambda errors, and an SNS or
email notification when a message arrives.

## 7. Try these yourself

- Change the text in `site/index.html` and run `.\deploy.ps1 dev`. Watch it
  upload the file and clear the cache.
- Break a unit test on purpose (change `201` to `200` in `app.py`), run the
  tests, and read the failure.
- In the AWS console, open **DynamoDB → Tables → secure-site-dev-contact-messages
  → Explore items** after sending the form.
- In **CloudWatch → Log groups → /aws/lambda/secure-site-dev-contact**, find the
  "Saved message" line, and check there's no email in it.
