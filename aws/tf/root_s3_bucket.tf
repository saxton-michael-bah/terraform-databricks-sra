# EXPLANATION: Create the workspace root bucket

resource "aws_s3_bucket" "root_storage_bucket" {
  count         = local.is_serverless ? 0 : 1
  bucket        = "${var.resource_prefix}-workspace-root-storage"
  force_destroy = var.s3_force_destroy
  tags = {
    Name    = "${var.resource_prefix}-workspace-root-storage"
    Project = var.resource_prefix
  }
}

resource "aws_s3_bucket_versioning" "root_bucket_versioning" {
  count  = local.is_serverless ? 0 : 1
  bucket = aws_s3_bucket.root_storage_bucket[0].id
  versioning_configuration {
    status = "Enabled"
  }
}

# Versioning lets overwritten or deleted objects be recovered. The bucket holds Delta Lake data, so noncurrent
# versions expire after data_bucket_noncurrent_version_expiration_days (Databricks recommends 7 days or less).
resource "aws_s3_bucket_lifecycle_configuration" "root_storage_bucket" {
  count  = local.is_serverless ? 0 : 1
  bucket = aws_s3_bucket.root_storage_bucket[0].id

  rule {
    id     = "expire-noncurrent-versions"
    status = "Enabled"
    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.data_bucket_noncurrent_version_expiration_days
    }

    expiration {
      expired_object_delete_marker = true
    }
  }

  rule {
    id     = "abort-incomplete-multipart-uploads"
    status = "Enabled"
    filter {}

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  depends_on = [aws_s3_bucket_versioning.root_bucket_versioning]
}

resource "aws_s3_bucket_server_side_encryption_configuration" "root_storage_bucket" {
  count  = local.is_serverless ? 0 : 1
  bucket = aws_s3_bucket.root_storage_bucket[0].bucket
  rule {
    bucket_key_enabled = true
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.workspace_storage[0].arn
    }
  }
  depends_on = [aws_kms_alias.workspace_storage_key_alias]
}

resource "aws_s3_bucket_public_access_block" "root_storage_bucket" {
  count                   = local.is_serverless ? 0 : 1
  bucket                  = aws_s3_bucket.root_storage_bucket[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
  depends_on              = [aws_s3_bucket.root_storage_bucket]
}

data "databricks_aws_bucket_policy" "this" {
  count                    = local.is_serverless ? 0 : 1
  databricks_e2_account_id = var.databricks_account_id
  aws_partition            = local.assume_role_partition
  bucket                   = aws_s3_bucket.root_storage_bucket[0].bucket
}

resource "aws_s3_bucket_policy" "root_bucket_policy" {
  count      = local.is_serverless ? 0 : 1
  bucket     = aws_s3_bucket.root_storage_bucket[0].id
  policy     = data.databricks_aws_bucket_policy.this[0].json
  depends_on = [aws_s3_bucket_public_access_block.root_storage_bucket]

  lifecycle {
    ignore_changes = [policy]
  }
}
# Preserve state across count addition for the serverless workspace variant
moved {
  from = aws_s3_bucket.root_storage_bucket
  to   = aws_s3_bucket.root_storage_bucket[0]
}

moved {
  from = aws_s3_bucket_versioning.root_bucket_versioning
  to   = aws_s3_bucket_versioning.root_bucket_versioning[0]
}

moved {
  from = aws_s3_bucket_server_side_encryption_configuration.root_storage_bucket
  to   = aws_s3_bucket_server_side_encryption_configuration.root_storage_bucket[0]
}

moved {
  from = aws_s3_bucket_public_access_block.root_storage_bucket
  to   = aws_s3_bucket_public_access_block.root_storage_bucket[0]
}

moved {
  from = aws_s3_bucket_policy.root_bucket_policy
  to   = aws_s3_bucket_policy.root_bucket_policy[0]
}
