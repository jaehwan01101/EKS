# 접근 로그: 요청 한 건마다 "언제, 어떤 주소, 어떤 결과, 몇 초"를 남긴다.
# CloudWatch 지표는 "몇 건"만 알려 준다. 특정 요청을 깊이 조사할 때 이 로그를 Athena(SQL)로 검색한다.
# 장애 첫 5분에 보는 곳은 Grafana 이고, 이 로그는 가끔 깊이 파는 용도라 Grafana 에 연결하지 않는다.
#
# 경로:
#   alb/AWSLogs/<계정>/elasticloadbalancing/<리전>/yyyy/MM/dd/...   ALB 가 직접 쓴다 (Ingress 어노테이션으로 켬)
#   AWSLogs/<계정>/CloudFront/<배포 ID>/yyyy/MM/dd/HH/...            CloudFront 로그 전달(v2)이 쓴다
#   athena-results/                                                 Athena 조회 결과
locals {
  access_logs_bucket = "${var.project}-access-logs-${data.aws_caller_identity.current.account_id}"
  account_id         = data.aws_caller_identity.current.account_id
}

resource "aws_s3_bucket" "access_logs" {
  bucket = local.access_logs_bucket
}

resource "aws_s3_bucket_ownership_controls" "access_logs" {
  bucket = aws_s3_bucket.access_logs.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "access_logs" {
  bucket                  = aws_s3_bucket.access_logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# ALB 접근 로그는 SSE-S3 만 지원한다 (KMS 불가).
resource "aws_s3_bucket_server_side_encryption_configuration" "access_logs" {
  bucket = aws_s3_bucket.access_logs.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "access_logs" {
  bucket = aws_s3_bucket.access_logs.id
  rule {
    id     = "expire-logs-after-30-days"
    status = "Enabled"
    filter {}
    expiration {
      days = 30
    }
  }
}

# 쓰기 권한은 로그를 쓰는 두 서비스에만, 각자의 경로에만 준다.
data "aws_iam_policy_document" "access_logs" {
  statement {
    sid       = "AlbAccessLogWrite"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.access_logs.arn}/alb/AWSLogs/${local.account_id}/*"]
    principals {
      type        = "Service"
      identifiers = ["logdelivery.elasticloadbalancing.amazonaws.com"]
    }
  }

  statement {
    sid       = "CloudFrontLogDeliveryWrite"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.access_logs.arn}/AWSLogs/${local.account_id}/CloudFront/*"]
    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "s3:x-amz-acl"
      values   = ["bucket-owner-full-control"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:logs:us-east-1:${local.account_id}:delivery-source:*"]
    }
  }
}

resource "aws_s3_bucket_policy" "access_logs" {
  bucket = aws_s3_bucket.access_logs.id
  policy = data.aws_iam_policy_document.access_logs.json
}

# ---------- CloudFront 로그 전달 (v2). API 는 us-east-1 에서 호출해야 한다. ----------
resource "aws_cloudwatch_log_delivery_source" "cloudfront" {
  region       = "us-east-1"
  name         = "${var.project}-cloudfront"
  log_type     = "ACCESS_LOGS"
  resource_arn = aws_cloudfront_distribution.this.arn
}

resource "aws_cloudwatch_log_delivery_destination" "access_logs_s3" {
  region        = "us-east-1"
  name          = "${var.project}-access-logs-s3"
  output_format = "json" # 만든 뒤에는 바꿀 수 없다
  delivery_destination_configuration {
    destination_resource_arn = aws_s3_bucket.access_logs.arn
  }
}

resource "aws_cloudwatch_log_delivery" "cloudfront" {
  region                   = "us-east-1"
  delivery_source_name     = aws_cloudwatch_log_delivery_source.cloudfront.name
  delivery_destination_arn = aws_cloudwatch_log_delivery_destination.access_logs_s3.arn
  # AWS 가 앞에 AWSLogs/<계정>/CloudFront/ 를 붙인다. Athena 테이블의 경로 규칙과 같아야 한다.
  s3_delivery_configuration {
    suffix_path = "{DistributionId}/{yyyy}/{MM}/{dd}/{HH}"
  }

  depends_on = [aws_s3_bucket_policy.access_logs]
}

# ---------- Athena: S3 의 로그 파일을 SQL 로 검색한다 ----------
# 파티션 투영(projection): 날짜 경로를 규칙으로 계산한다. 파티션을 따로 등록(MSCK REPAIR)할 필요가 없다.
resource "aws_athena_workgroup" "logs" {
  name          = "${var.project}-logs"
  force_destroy = true
  configuration {
    enforce_workgroup_configuration = true
    result_configuration {
      output_location = "s3://${aws_s3_bucket.access_logs.bucket}/athena-results/"
    }
  }
}

resource "aws_glue_catalog_database" "logs" {
  name = "${var.project}_logs"
}

# ALB 로그 테이블. 열과 정규식은 AWS Athena 문서(ALB 로그, 파티션 투영)의 정의를 따른다.
# 정규식 끝의 ( .*)? 는 ALB 가 나중에 필드를 추가해도 파싱이 깨지지 않게 한다.
resource "aws_glue_catalog_table" "alb" {
  name          = "alb_access_logs"
  database_name = aws_glue_catalog_database.logs.name
  table_type    = "EXTERNAL_TABLE"

  parameters = {
    EXTERNAL                       = "TRUE"
    "projection.enabled"           = "true"
    "projection.day.type"          = "date"
    "projection.day.range"         = "2026/11/01,NOW"
    "projection.day.format"        = "yyyy/MM/dd"
    "projection.day.interval"      = "1"
    "projection.day.interval.unit" = "DAYS"
    "storage.location.template"    = "s3://${aws_s3_bucket.access_logs.bucket}/alb/AWSLogs/${local.account_id}/elasticloadbalancing/${var.region}/$${day}"
  }

  partition_keys {
    name = "day"
    type = "string"
  }

  storage_descriptor {
    location      = "s3://${aws_s3_bucket.access_logs.bucket}/alb/AWSLogs/${local.account_id}/elasticloadbalancing/${var.region}/"
    input_format  = "org.apache.hadoop.mapred.TextInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"

    ser_de_info {
      serialization_library = "org.apache.hadoop.hive.serde2.RegexSerDe"
      parameters = {
        "serialization.format" = "1"
        "input.regex"          = "([^ ]*) ([^ ]*) ([^ ]*) ([^ ]*):([0-9]*) ([^ ]*)[:-]([0-9]*) ([-.0-9]*) ([-.0-9]*) ([-.0-9]*) (|[-0-9]*) (-|[-0-9]*) ([-0-9]*) ([-0-9]*) \"([^ ]*) (.*) (- |[^ ]*)\" \"([^\"]*)\" ([A-Z0-9-_]+) ([A-Za-z0-9.-]*) ([^ ]*) \"([^\"]*)\" \"([^\"]*)\" \"([^\"]*)\" ([-.0-9]*) ([^ ]*) \"([^\"]*)\" \"([^\"]*)\" \"([^ ]*)\" \"([^\\s]+?)\" \"([^\\s]+)\" \"([^ ]*)\" \"([^ ]*)\" ?([^ ]*)?(?: \"([^\"]*)\" \"([^\"]*)\" \"([^\"]*)\")?(?: ([^ ]*))? ?( .*)?"
      }
    }

    dynamic "columns" {
      for_each = [
        ["type", "string"], ["time", "string"], ["elb", "string"], ["client_ip", "string"], ["client_port", "int"],
        ["target_ip", "string"], ["target_port", "int"], ["request_processing_time", "double"],
        ["target_processing_time", "double"], ["response_processing_time", "double"], ["elb_status_code", "int"],
        ["target_status_code", "string"], ["received_bytes", "bigint"], ["sent_bytes", "bigint"],
        ["request_verb", "string"], ["request_url", "string"], ["request_proto", "string"], ["user_agent", "string"],
        ["ssl_cipher", "string"], ["ssl_protocol", "string"], ["target_group_arn", "string"], ["trace_id", "string"],
        ["domain_name", "string"], ["chosen_cert_arn", "string"], ["matched_rule_priority", "string"],
        ["request_creation_time", "string"], ["actions_executed", "string"], ["redirect_url", "string"],
        ["lambda_error_reason", "string"], ["target_port_list", "string"], ["target_status_code_list", "string"],
        ["classification", "string"], ["classification_reason", "string"], ["conn_trace_id", "string"],
        ["transformed_host", "string"], ["transformed_uri", "string"], ["request_transform_status", "string"],
        ["ip_address", "string"],
      ]
      content {
        name = columns.value[0]
        type = columns.value[1]
      }
    }
  }
}

# CloudFront 로그 테이블 (JSON). 열은 AWS Athena 문서(CloudFront JSON 로그, 파티션 투영)의 정의를 따른다.
resource "aws_glue_catalog_table" "cloudfront" {
  name          = "cloudfront_access_logs"
  database_name = aws_glue_catalog_database.logs.name
  table_type    = "EXTERNAL_TABLE"

  parameters = {
    EXTERNAL                           = "TRUE"
    "projection.enabled"               = "true"
    "projection.distributionid.type"   = "enum"
    "projection.distributionid.values" = aws_cloudfront_distribution.this.id
    "projection.year.type"             = "integer"
    "projection.year.range"            = "2026,2030"
    "projection.month.type"            = "integer"
    "projection.month.range"           = "01,12"
    "projection.month.digits"          = "2"
    "projection.day.type"              = "integer"
    "projection.day.range"             = "01,31"
    "projection.day.digits"            = "2"
    "projection.hour.type"             = "integer"
    "projection.hour.range"            = "00,23"
    "projection.hour.digits"           = "2"
    "storage.location.template"        = "s3://${aws_s3_bucket.access_logs.bucket}/AWSLogs/${local.account_id}/CloudFront/$${distributionid}/$${year}/$${month}/$${day}/$${hour}/"
  }

  dynamic "partition_keys" {
    for_each = [["distributionid", "string"], ["year", "int"], ["month", "int"], ["day", "int"], ["hour", "int"]]
    content {
      name = partition_keys.value[0]
      type = partition_keys.value[1]
    }
  }

  storage_descriptor {
    location      = "s3://${aws_s3_bucket.access_logs.bucket}/AWSLogs/${local.account_id}/CloudFront/"
    input_format  = "org.apache.hadoop.mapred.TextInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"

    ser_de_info {
      serialization_library = "org.openx.data.jsonserde.JsonSerDe"
      parameters = {
        paths = "c-ip,c-port,cs(Cookie),cs(Host),cs(Referer),cs(User-Agent),cs-bytes,cs-method,cs-protocol,cs-protocol-version,cs-uri-query,cs-uri-stem,date,fle-encrypted-fields,fle-status,sc-bytes,sc-content-len,sc-content-type,sc-range-end,sc-range-start,sc-status,ssl-cipher,ssl-protocol,time,time-taken,time-to-first-byte,x-edge-detailed-result-type,x-edge-location,x-edge-request-id,x-edge-response-result-type,x-edge-result-type,x-forwarded-for,x-host-header"
      }
    }

    dynamic "columns" {
      for_each = [
        "date", "time", "x-edge-location", "sc-bytes", "c-ip", "cs-method", "cs(host)", "cs-uri-stem", "sc-status",
        "cs(referer)", "cs(user-agent)", "cs-uri-query", "cs(cookie)", "x-edge-result-type", "x-edge-request-id",
        "x-host-header", "cs-protocol", "cs-bytes", "time-taken", "x-forwarded-for", "ssl-protocol", "ssl-cipher",
        "x-edge-response-result-type", "cs-protocol-version", "fle-status", "fle-encrypted-fields", "c-port",
        "time-to-first-byte", "x-edge-detailed-result-type", "sc-content-type", "sc-content-len", "sc-range-start",
        "sc-range-end",
      ]
      content {
        name = columns.value
        type = "string"
      }
    }
  }
}
