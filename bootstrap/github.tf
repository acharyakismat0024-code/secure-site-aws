# GitHub Actions -> AWS with OIDC: no AWS keys are stored in GitHub.
# GitHub gets a short-lived token per job; AWS checks which repo and which
# environment it came from before handing out a role.
#
#   secure-site-github-plan         pull requests, read-only, both environments
#   secure-site-github-deploy-dev   jobs in the GitHub "dev" environment
#   secure-site-github-deploy-prod  jobs in the GitHub "prod" environment
#
# Each deploy role can only touch resources named <project>-<env>-* and its
# own environment's state file.

locals {
  github_enabled = var.github_repo != null
  environments   = local.github_enabled ? toset(["dev", "prod"]) : toset([])
  account_id     = data.aws_caller_identity.current.account_id
  oidc_host      = "token.actions.githubusercontent.com"

  # The "sub" claim GitHub puts in each job's token. Newer repos include the
  # numeric owner and repo IDs:  repo:<owner>@<id>/<repo>@<id>:environment:dev
  # Pinning the IDs means a deleted and re-created repo with the same name
  # can't use these roles.
  repo       = var.github_repo == null ? "/" : var.github_repo
  repo_parts = split("/", local.repo)
  github_subject = (var.github_repo_ids == null
    ? "repo:${local.repo}"
    : "repo:${local.repo_parts[0]}@${var.github_repo_ids.owner}/${local.repo_parts[1]}@${var.github_repo_ids.repo}"
  )
}

resource "aws_iam_openid_connect_provider" "github" {
  count = local.github_enabled ? 1 : 0

  url            = "https://${local.oidc_host}"
  client_id_list = ["sts.amazonaws.com"]
}

# --- Plan role (pull requests) -----------------------------------------------

data "aws_iam_policy_document" "plan_trust" {
  count = local.github_enabled ? 1 : 0

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github[0].arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = ["${local.github_subject}:pull_request"]
    }
  }
}

resource "aws_iam_role" "plan" {
  count = local.github_enabled ? 1 : 0

  name               = "${var.project}-github-plan"
  assume_role_policy = data.aws_iam_policy_document.plan_trust[0].json
}

resource "aws_iam_role_policy_attachment" "plan_read_only" {
  count = local.github_enabled ? 1 : 0

  role       = aws_iam_role.plan[0].name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "plan" {
  # terraform plan refreshes the origin secret, so it has to read it.
  statement {
    sid       = "ReadProjectSecrets"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = ["arn:aws:secretsmanager:*:${local.account_id}:secret:${var.project}-*/*"]
  }

  statement {
    sid       = "DecryptThroughSecretsManager"
    actions   = ["kms:Decrypt"]
    resources = ["*"]

    condition {
      test     = "StringLike"
      variable = "kms:ViaService"
      values   = ["secretsmanager.*.amazonaws.com"]
    }
  }

  # ReadOnlyAccess would allow reading the messages people sent. Plans don't
  # need that.
  statement {
    sid       = "NoReadingMessages"
    effect    = "Deny"
    actions   = ["dynamodb:GetItem", "dynamodb:BatchGetItem", "dynamodb:Query", "dynamodb:Scan"]
    resources = ["arn:aws:dynamodb:*:${local.account_id}:table/${var.project}-*"]
  }
}

resource "aws_iam_role_policy" "plan" {
  count = local.github_enabled ? 1 : 0

  name   = "plan-extras"
  role   = aws_iam_role.plan[0].id
  policy = data.aws_iam_policy_document.plan.json
}

# --- Deploy roles (one per environment) ---------------------------------------

data "aws_iam_policy_document" "deploy_trust" {
  for_each = local.environments

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github[0].arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = ["${local.github_subject}:environment:${each.key}"]
    }
  }
}

resource "aws_iam_role" "deploy" {
  for_each = local.environments

  name               = "${var.project}-github-deploy-${each.key}"
  assume_role_policy = data.aws_iam_policy_document.deploy_trust[each.key].json
}

data "aws_iam_policy_document" "deploy" {
  for_each = local.environments

  # Only this environment's state file.
  statement {
    sid       = "ListOwnState"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.state.arn]

    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      # env:/ is where Terraform looks for workspaces; it lists it on every run.
      values = ["envs/${each.key}/*", "env:/*"]
    }
  }

  statement {
    sid       = "ReadWriteOwnState"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.state.arn}/envs/${each.key}/*"]
  }

  # Resources whose ARNs contain their name: limit to <project>-<env>-*.
  statement {
    sid = "ManageNamedResources"
    actions = [
      "s3:*",
      "lambda:*",
      "dynamodb:*",
      "logs:*",
      "secretsmanager:*",
    ]
    resources = [
      "arn:aws:s3:::${var.project}-${each.key}-*",
      "arn:aws:s3:::${var.project}-${each.key}-*/*",
      "arn:aws:lambda:*:${local.account_id}:function:${var.project}-${each.key}-*",
      "arn:aws:dynamodb:*:${local.account_id}:table/${var.project}-${each.key}-*",
      "arn:aws:logs:*:${local.account_id}:log-group:/aws/lambda/${var.project}-${each.key}-*",
      "arn:aws:logs:*:${local.account_id}:log-group:/aws/apigateway/${var.project}-${each.key}-*",
      "arn:aws:secretsmanager:*:${local.account_id}:secret:${var.project}-${each.key}/*",
    ]
  }

  # KMS key ARNs are random IDs, so match on the Environment tag instead.
  statement {
    sid       = "CreateKeysTaggedForThisEnv"
    actions   = ["kms:CreateKey", "kms:TagResource"]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/Environment"
      values   = [each.key]
    }
  }

  statement {
    sid       = "ManageKeysTaggedForThisEnv"
    actions   = ["kms:*"]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Environment"
      values   = [each.key]
    }
  }

  statement {
    sid       = "ManageOwnKeyAlias"
    actions   = ["kms:CreateAlias", "kms:DeleteAlias", "kms:UpdateAlias"]
    resources = ["arn:aws:kms:*:${local.account_id}:alias/${var.project}-${each.key}"]
  }

  # These services use random IDs in their ARNs, so they can't be limited
  # by name here.
  statement {
    sid = "ServicesWithoutNamedArns"
    actions = [
      "cloudfront:*",
      "wafv2:*",
      "apigateway:*",
      "kms:ListAliases",
      "logs:DescribeLogGroups",
      "logs:CreateLogDelivery",
      "logs:GetLogDelivery",
      "logs:UpdateLogDelivery",
      "logs:DeleteLogDelivery",
      "logs:ListLogDeliveries",
      "logs:PutResourcePolicy",
      "logs:DescribeResourcePolicies",
    ]
    resources = ["*"]
  }

  # The Lambda's role, and passing it to Lambda only.
  statement {
    sid = "ManageLambdaRole"
    actions = [
      "iam:CreateRole",
      "iam:DeleteRole",
      "iam:GetRole",
      "iam:TagRole",
      "iam:UntagRole",
      "iam:UpdateAssumeRolePolicy",
      "iam:PutRolePolicy",
      "iam:GetRolePolicy",
      "iam:DeleteRolePolicy",
      "iam:ListRolePolicies",
      "iam:ListAttachedRolePolicies",
      "iam:ListInstanceProfilesForRole",
    ]
    resources = ["arn:aws:iam::${local.account_id}:role/${var.project}-${each.key}-*"]
  }

  statement {
    sid       = "PassLambdaRole"
    actions   = ["iam:PassRole"]
    resources = ["arn:aws:iam::${local.account_id}:role/${var.project}-${each.key}-*"]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "deploy" {
  for_each = local.environments

  name   = "deploy-${each.key}"
  role   = aws_iam_role.deploy[each.key].id
  policy = data.aws_iam_policy_document.deploy[each.key].json
}
