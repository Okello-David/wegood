terraform {
  # 1.11+ for write-only arguments (the SSM values never enter the state).
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.7"
    }
  }

  # State lives in the S3 bucket made by infra/bootstrap. The bucket name is
  # passed at `terraform init` (-backend-config), so the account ID isn't in
  # git. use_lockfile = S3-native locking (Terraform 1.10+), the current
  # recommendation; the old DynamoDB lock table is deprecated.
  backend "s3" {
    key          = "wegood/main.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.aws_region
  # Every resource gets these tags: easy to find and to see what costs money.
  default_tags {
    tags = {
      project    = var.project
      managed_by = "terraform"
    }
  }
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

# Made by infra/bootstrap: the ceiling for the roles below (see its comments).
data "aws_iam_policy" "boundary" {
  name = "${var.project}-workload-boundary"
}

locals {
  account  = data.aws_caller_identity.current.account_id
  region   = data.aws_region.current.region
  function = "${var.project}-jobs"
}
