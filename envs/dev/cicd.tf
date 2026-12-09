# CI/CD access: lets GitHub Actions deploy WITHOUT any stored AWS keys (OIDC).

variable "github_repo" {
  description = "GitHub repository allowed to deploy, as OWNER/REPO (case-sensitive). Empty = no CI/CD role."
  type        = string
  default     = ""
}

variable "create_github_oidc_provider" {
  description = "Set to false if this AWS account already has a GitHub OIDC provider"
  type        = bool
  default     = true
}

locals {
  cicd_enabled    = var.github_repo != ""
  github_oidc_url = "token.actions.githubusercontent.com"
}

resource "aws_iam_openid_connect_provider" "github" {
  count          = local.cicd_enabled && var.create_github_oidc_provider ? 1 : 0
  url            = "https://${local.github_oidc_url}"
  client_id_list = ["sts.amazonaws.com"]
  thumbprint_list = [
    "6938fd4d98bab03faadb97b34396831e3780aea1",
    "1c58a3a8518e8759bf075b76b750d4f2df264fcd",
  ]
}

data "aws_iam_openid_connect_provider" "github" {
  count = local.cicd_enabled && !var.create_github_oidc_provider ? 1 : 0
  url   = "https://${local.github_oidc_url}"
}

locals {
  github_oidc_provider_arn = !local.cicd_enabled ? "" : (
    var.create_github_oidc_provider
    ? aws_iam_openid_connect_provider.github[0].arn
    : data.aws_iam_openid_connect_provider.github[0].arn
  )
}

# Trust policy: only THIS repo, and only jobs that run in the "production"
# GitHub environment (which requires a human approval), can assume the role.
data "aws_iam_policy_document" "github_assume" {
  count = local.cicd_enabled ? 1 : 0

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [local.github_oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_url}:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_url}:sub"
      values   = ["repo:${var.github_repo}:environment:production"]
    }
  }
}

resource "aws_iam_role" "github_actions" {
  count              = local.cicd_enabled ? 1 : 0
  name               = "${local.name}-github-actions"
  assume_role_policy = data.aws_iam_policy_document.github_assume[0].json
}

# Permissions: just enough to push the image and roll out a new task definition.
data "aws_iam_policy_document" "github_deploy" {
  count = local.cicd_enabled ? 1 : 0

  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid = "EcrPushToAppRepoOnly"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "ecr:PutImage",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
      "ecr:DescribeImages",
    ]
    resources = [module.ecr.repository_arn]
  }

  statement {
    sid       = "EcsTaskDefinitions"
    actions   = ["ecs:DescribeTaskDefinition", "ecs:RegisterTaskDefinition"]
    resources = ["*"] # these two actions do not support resource-level permissions
  }

  statement {
    sid       = "EcsDeployThisServiceOnly"
    actions   = ["ecs:UpdateService", "ecs:DescribeServices"]
    resources = [module.ecs.service_arn]
  }

  statement {
    sid       = "PassOnlyTheTaskRolesToEcs"
    actions   = ["iam:PassRole"]
    resources = [module.ecs.execution_role_arn, module.ecs.task_role_arn]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }

  statement {
    sid       = "FindLoadBalancerForDastScan"
    actions   = ["elasticloadbalancing:DescribeLoadBalancers"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "github_deploy" {
  count  = local.cicd_enabled ? 1 : 0
  name   = "deploy-app"
  role   = aws_iam_role.github_actions[0].id
  policy = data.aws_iam_policy_document.github_deploy[0].json
}

output "github_actions_role_arn" {
  description = "Put this value in the GitHub repo variable AWS_ROLE_ARN"
  value       = local.cicd_enabled ? aws_iam_role.github_actions[0].arn : null
}
