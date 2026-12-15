output "state_bucket_name" {
  description = "Bucket S3 que guarda o state do root shared/."
  value       = aws_s3_bucket.state.bucket
}

output "backend_config" {
  description = "Conteudo de shared/backend.hcl."
  value       = <<-EOT
    bucket = "${aws_s3_bucket.state.bucket}"
    region = "${var.aws_region}"
  EOT
}
