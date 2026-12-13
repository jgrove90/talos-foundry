# Remote state on the owner's TrueNAS (RustFS, S3-compatible).
# Credentials: AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY from env.sh, loaded by
# the Makefile. The AWS provider uses a named profile instead (providers.tf),
# so the two credential sets never mix.
# One key per environment: dev and prod must never share a state file.
terraform {
  backend "s3" {
    bucket         = "terraform-state"
    key            = "aws-talos-foundry/prod/terraform.tfstate"
    region         = "us-east-1" # required by the backend, ignored by RustFS
    endpoints      = { s3 = "https://nas.alarlab.dev:30292" }
    use_path_style = true
    use_lockfile   = true # S3 conditional writes; verified working on RustFS (412 on 2nd write)

    # Not AWS: skip the AWS-only checks
    skip_credentials_validation = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
  }
}
