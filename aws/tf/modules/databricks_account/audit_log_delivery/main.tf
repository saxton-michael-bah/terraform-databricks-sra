# Terraform Documentation: https://registry.terraform.io/providers/databricks/databricks/latest/docs/resources/mws_log_delivery

# S3 Bucket
resource "aws_s3_bucket" "log_delivery" {
  bucket        = "${var.resource_prefix}-audit-log-delivery"
  force_destroy = var.s3_force_destroy
  tags = {
    Name    = "${var.resource_prefix}-audit-log-delivery"
    Project = var.resource_prefix
  }
}

# S3 Public Access Block
resource "aws_s3_bucket_public_access_block" "log_delivery" {
  bucket                  = aws_s3_bucket.log_delivery.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
  depends_on              = [aws_s3_bucket.log_delivery]
}

# S3 Bucket Versioning
resource "aws_s3_bucket_versioning" "log_delivery_versioning" {
  bucket = aws_s3_bucket.log_delivery.id
  versioning_configuration {
    status = "Enabled"
  }
}

# CMK for audit log objects
resource "aws_kms_key" "log_delivery" {
  description         = "KMS key for Databricks audit log delivery"
  enable_key_rotation = true
  policy = jsonencode({
    Version = "2012-10-17"
    Id      = "key-policy-audit-log-delivery"
    Statement = [
      {
        Sid       = "Enable IAM User Permissions"
        Effect    = "Allow"
        Principal = { AWS = [var.cmk_admin_arn] }
        Action    = "kms:*"
        Resource  = "*"
      },
      {
        Sid       = "Allow audit log delivery role to encrypt logs"
        Effect    = "Allow"
        Principal = { AWS = [aws_iam_role.log_delivery.arn] }
        Action    = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey*", "kms:DescribeKey"]
        Resource  = "*"
      }
    ]
  })
  tags = {
    Name    = "${var.resource_prefix}-audit-log-delivery-key"
    Project = var.resource_prefix
  }
}

resource "aws_kms_alias" "log_delivery" {
  name          = "alias/${var.resource_prefix}-audit-log-delivery-key"
  target_key_id = aws_kms_key.log_delivery.id
}

# S3 Server-Side Encryption with the CMK
resource "aws_s3_bucket_server_side_encryption_configuration" "log_delivery" {
  bucket = aws_s3_bucket.log_delivery.id
  rule {
    bucket_key_enabled = true
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.log_delivery.arn
    }
  }
}

# Retain audit logs for log_retention_days, archiving them to Glacier Instant Retrieval after
# log_archive_after_days.
resource "aws_s3_bucket_lifecycle_configuration" "log_delivery" {
  bucket = aws_s3_bucket.log_delivery.id

  rule {
    id     = "log-retention"
    status = "Enabled"
    filter {}

    transition {
      days          = var.log_archive_after_days
      storage_class = "GLACIER_IR"
    }

    expiration {
      days = var.log_retention_days
    }

    noncurrent_version_expiration {
      noncurrent_days = var.noncurrent_version_expiration_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  depends_on = [aws_s3_bucket_versioning.log_delivery_versioning]
}

# Bucket Policy Data Source
data "databricks_aws_bucket_policy" "log_delivery" {
  full_access_role = aws_iam_role.log_delivery.arn
  aws_partition    = var.aws_assume_partition
  bucket           = aws_s3_bucket.log_delivery.bucket
}

# Bucket policy: the Databricks-generated policy plus a deny on any request that does not use TLS
data "aws_iam_policy_document" "log_delivery" {
  source_policy_documents = [data.databricks_aws_bucket_policy.log_delivery.json]

  statement {
    sid     = "AllowSSLRequestsOnly"
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.log_delivery.arn,
      "${aws_s3_bucket.log_delivery.arn}/*",
    ]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

# Bucket Policy
resource "aws_s3_bucket_policy" "log_delivery" {
  bucket     = aws_s3_bucket.log_delivery.id
  policy     = data.aws_iam_policy_document.log_delivery.json
  depends_on = [aws_s3_bucket_public_access_block.log_delivery]
}

# Assume Role
data "databricks_aws_assume_role_policy" "log_delivery" {
  external_id      = var.databricks_account_id
  for_log_delivery = true
  aws_partition    = var.aws_assume_partition
}

# IAM Role
resource "aws_iam_role" "log_delivery" {
  name               = "${var.resource_prefix}-audit-log-delivery-role"
  description        = "(${var.resource_prefix}) Audit Log Delivery role"
  assume_role_policy = data.databricks_aws_assume_role_policy.log_delivery.json
  tags = {
    Name    = "${var.resource_prefix}-audit-log-delivery-role"
    Project = var.resource_prefix
  }
}

# Inline Role Policy
# Grants the log delivery role explicit S3 permissions on the bucket, matching Databricks' documented
# log delivery credential setup. Required in addition to the bucket policy. Object-level statements are
# scoped to the delivery_path_prefix ("audit-logs") used by databricks_mws_log_delivery below.
resource "aws_iam_role_policy" "log_delivery" {
  name = "${var.resource_prefix}-audit-log-delivery-inline"
  role = aws_iam_role.log_delivery.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "GetBucketLocation"
        Effect   = "Allow"
        Action   = ["s3:GetBucketLocation"]
        Resource = aws_s3_bucket.log_delivery.arn
      },
      {
        Sid    = "ObjectAccess"
        Effect = "Allow"
        Action = [
          "s3:AbortMultipartUpload",
          "s3:DeleteObject",
          "s3:GetObject",
          "s3:ListMultipartUploadParts",
          "s3:PutObject",
          "s3:PutObjectAcl",
        ]
        Resource = [
          "${aws_s3_bucket.log_delivery.arn}/audit-logs/",
          "${aws_s3_bucket.log_delivery.arn}/audit-logs/*",
        ]
      },
      {
        Sid      = "ListBucket"
        Effect   = "Allow"
        Action   = ["s3:ListBucket", "s3:ListBucketMultipartUploads"]
        Resource = aws_s3_bucket.log_delivery.arn
      },
      {
        Sid      = "UseLogDeliveryKey"
        Effect   = "Allow"
        Action   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey*", "kms:DescribeKey"]
        Resource = aws_kms_key.log_delivery.arn
      },
    ]
  })
}

# Wait for Role
resource "time_sleep" "wait" {
  depends_on = [
    aws_iam_role.log_delivery,
    aws_iam_role_policy.log_delivery
  ]
  create_duration = "10s"
}

# Log Credential
resource "databricks_mws_credentials" "log_writer" {
  credentials_name = "${var.resource_prefix}-audit-log-delivery-credential"
  role_arn         = aws_iam_role.log_delivery.arn
  depends_on = [
    time_sleep.wait
  ]
}

# Log Storage Configuration
resource "databricks_mws_storage_configurations" "log_bucket" {
  account_id                 = var.databricks_account_id
  storage_configuration_name = "${var.resource_prefix}-audit-log-delivery-storage"
  bucket_name                = aws_s3_bucket.log_delivery.bucket
}

# Log Delivery
resource "databricks_mws_log_delivery" "audit_logs" {
  account_id               = var.databricks_account_id
  credentials_id           = databricks_mws_credentials.log_writer.credentials_id
  storage_configuration_id = databricks_mws_storage_configurations.log_bucket.storage_configuration_id
  delivery_path_prefix     = "audit-logs"
  config_name              = "Audit Logs"
  log_type                 = "AUDIT_LOGS"
  output_format            = "JSON"
}