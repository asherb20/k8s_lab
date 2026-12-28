terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
  backend "s3" {
    bucket       = "REPLACE-tfstate"
    key          = "eks/terraform.tfstate"
    region       = "us-east-2"
    encrypt      = true
    use_lockfile = true
  }
}

variable "region" {
  type    = string
  default = "us-east-2"
}

variable "admin_cidr" {
  type        = string
  description = "Your public IP as x.x.x.x/32"
}

provider "aws" {
  region = var.region
  default_tags {
    tags = { Project = "k8s-lab", Ephemeral = "true" }
  }
}

data "aws_availability_zones" "available" {
  state = "available"
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 6.9"

  name = "k8s-lab-eks"
  cidr = "10.20.0.0/16"

  azs                     = slice(data.aws_availability_zones.available.names, 0, 2)
  public_subnets          = ["10.20.0.0/20", "10.20.16.0/20"]
  map_public_ip_on_launch = true
  enable_nat_gateway      = false
}

module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 21.31"

  name               = "k8s-lab-eks"
  kubernetes_version = "1.36"
  upgrade_policy     = { support_type = "STANDARD" }

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.public_subnets

  endpoint_public_access                   = true
  endpoint_public_access_cidrs             = [var.admin_cidr]
  enable_cluster_creator_admin_permissions = true

  # Keep rebuilds cheap and clean: no per-cluster KMS key or log group
  create_kms_key              = false
  encryption_config           = null
  enabled_log_types           = []
  create_cloudwatch_log_group = false

  addons = {
    coredns    = {}
    kube-proxy = {}
    vpc-cni = {
      before_compute       = true
      configuration_values = jsonencode({ enableNetworkPolicy = "true" })
    }
  }

  eks_managed_node_groups = {
    spot = {
      capacity_type  = "SPOT"
      instance_types = ["t3.medium", "t3a.medium"]
      min_size       = 2
      max_size       = 2
      desired_size   = 2
    }
  }
}

output "update_kubeconfig" {
  value = "aws eks update-kubeconfig --region ${var.region} --name ${module.eks.cluster_name} --alias k8s-lab-eks"
}