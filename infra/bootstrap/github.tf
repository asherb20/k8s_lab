# Lets the eks-teardown workflow sign in to AWS without stored keys.
# The role can delete the ephemeral EKS stack, but can't create anything.

variable "github_subject" {
  type        = string
  description = "OIDC subject of the workflow, as printed by the eks-teardown workflow"
  validation {
    condition     = endswith(var.github_subject, ":ref:refs/heads/main") && !strcontains(var.github_subject, "*")
    error_message = "Must be an exact subject for the main branch, without wildcards."
  }
}

locals {
  account  = data.aws_caller_identity.current.account_id
  eks_name = "k8s-lab-eks"
}

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "teardown_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = [var.github_subject]
    }
  }
}

data "aws_iam_policy_document" "teardown" {
  statement {
    sid       = "StateList"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.tfstate.arn]
  }
  statement {
    sid       = "StateReadWrite"
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = ["${aws_s3_bucket.tfstate.arn}/eks/terraform.tfstate"]
  }
  statement {
    sid       = "StateLock"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.tfstate.arn}/eks/terraform.tfstate.tflock"]
  }
  statement {
    sid       = "ReadOnly"
    actions   = ["ec2:Describe*", "eks:DescribeAddonVersions", "eks:DescribeClusterVersions"]
    resources = ["*"]
  }
  statement {
    sid       = "ReadNodeImageVersion"
    actions   = ["ssm:GetParameter"]
    resources = ["arn:aws:ssm:${var.region}::parameter/aws/service/eks/optimized-ami/*"]
  }
  statement {
    sid = "DeleteEks"
    actions = [
      "eks:Describe*", "eks:List*",
      "eks:DeleteCluster", "eks:DeleteNodegroup", "eks:DeleteAddon",
      "eks:DeleteAccessEntry", "eks:DisassociateAccessPolicy",
    ]
    resources = [
      "arn:aws:eks:${var.region}:${local.account}:cluster/${local.eks_name}",
      "arn:aws:eks:${var.region}:${local.account}:*/${local.eks_name}/*",
    ]
  }
  statement {
    sid = "DeleteTaggedNetwork"
    actions = [
      "ec2:DeleteLaunchTemplate",
      "ec2:DeleteSecurityGroup", "ec2:RevokeSecurityGroupIngress", "ec2:RevokeSecurityGroupEgress",
      "ec2:DeleteRoute", "ec2:DisassociateRouteTable", "ec2:DeleteRouteTable",
      "ec2:DetachInternetGateway", "ec2:DeleteInternetGateway",
      "ec2:DeleteSubnet", "ec2:DeleteVpc",
    ]
    resources = ["arn:aws:ec2:${var.region}:${local.account}:*"]
    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Project"
      values   = ["k8s-lab"]
    }
  }
  statement {
    sid = "DeleteClusterRoles"
    actions = [
      "iam:GetRole", "iam:ListRolePolicies", "iam:ListAttachedRolePolicies",
      "iam:ListInstanceProfilesForRole", "iam:DetachRolePolicy", "iam:DeleteRole",
    ]
    resources = [
      "arn:aws:iam::${local.account}:role/${local.eks_name}-cluster-*",
      "arn:aws:iam::${local.account}:role/spot-eks-node-group-*",
    ]
  }
  statement {
    sid       = "ReadSelf"
    actions   = ["iam:GetRole"]
    resources = [aws_iam_role.teardown.arn]
  }
  statement {
    sid       = "DeleteClusterOidcProvider"
    actions   = ["iam:GetOpenIDConnectProvider", "iam:DeleteOpenIDConnectProvider"]
    resources = ["arn:aws:iam::${local.account}:oidc-provider/oidc.eks.${var.region}.amazonaws.com/id/*"]
  }
}

resource "aws_iam_role" "teardown" {
  name                 = "github-eks-teardown"
  assume_role_policy   = data.aws_iam_policy_document.teardown_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "teardown" {
  name   = "eks-teardown"
  role   = aws_iam_role.teardown.id
  policy = data.aws_iam_policy_document.teardown.json
}