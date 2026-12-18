terraform {
  required_providers {
    time = {
      source  = "hashicorp/time"
      version = ">= 0.5.0"
    }
  }
}

resource "aws_efs_file_system" "cache" {
  creation_token = "${var.name}-cache"

  performance_mode                = "generalPurpose"
  throughput_mode                 = var.throughput_mode
  provisioned_throughput_in_mibps = var.throughput_mode == "provisioned" ? var.provisioned_throughput : null

  tags = {
    Name = "${var.name}-cache"
  }

  lifecycle {
    precondition {
      condition     = var.throughput_mode != "provisioned" || var.provisioned_throughput != null
      error_message = "The provisioned throughput mode needs scalr_agent_cache_provisioned_throughput."
    }

    # Earlier releases created the token as "<name>-cache-cache". A new token replaces the
    # file system, so an existing deployment keeps its old one.
    ignore_changes = [creation_token]
  }
}

resource "aws_efs_mount_target" "cache" {
  count           = length(var.subnet_ids)
  file_system_id  = aws_efs_file_system.cache.id
  subnet_id       = var.subnet_ids[count.index]
  security_groups = [aws_security_group.efs.id]
}

# AWS recommends waiting 90 seconds for mount target DNS records to propagate.
# https://docs.aws.amazon.com/efs/latest/ug/mounting-fs-mount-cmd-dns-name.html
resource "time_sleep" "efs_dns" {
  create_duration = "90s"

  triggers = {
    mount_target_ids = join(",", aws_efs_mount_target.cache[*].id)
  }
}

resource "aws_security_group" "efs" {
  name        = "${var.name}-cache-efs-sg"
  description = "Security group for EFS"
  vpc_id      = var.vpc_id

  ingress {
    from_port       = 2049
    to_port         = 2049
    protocol        = "tcp"
    security_groups = [var.task_security_group_id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.name}-cache-efs-sg"
  }
}

moved {
  from = aws_efs_access_point.terraform_cache
  to   = aws_efs_access_point.scalr_agent_cache
}

resource "aws_efs_access_point" "scalr_agent_cache" {
  file_system_id = aws_efs_file_system.cache.id

  root_directory {
    # The path keeps its old name: a new path replaces the access point and empties the cache.
    path = "/terraform-cache"

    creation_info {
      owner_gid   = 0
      owner_uid   = 0
      permissions = "755"
    }
  }

  posix_user {
    gid = 0
    uid = 0
  }

  tags = {
    Name = "${var.name}-cache-access-point"
  }
}
