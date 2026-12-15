# APL_Temp on AWS: one EC2 server with a fixed IP, running the Flask app behind nginx.

# Newest Amazon Linux 2023 image, looked up automatically (no hard-coded AMI id).
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

# ---------- Firewall ----------

resource "aws_security_group" "web" {
  name        = "apl-temp-web"
  description = "APL_Temp: web open to all, SSH only from home"

  ingress {
    description = "HTTP: redirect to HTTPS + LetsEncrypt checks"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "HTTPS: web page + ESP32 readings"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "SSH from home only"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.my_ip_cidr]
  }

  egress {
    description = "Server may reach the internet (updates, GitHub, AWS APIs)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# ---------- Secret API key ----------

# Stored encrypted in Parameter Store, so it is never in GitHub or in the server's startup script.
resource "aws_ssm_parameter" "api_key" {
  name  = "/apl-temp/api_key"
  type  = "SecureString"
  value = var.api_key
}

# ---------- Email alerts (SNS) ----------

# The app publishes alarm messages to this topic; SNS emails them to every subscriber.
resource "aws_sns_topic" "alarms" {
  name = "apl-temp-alarms"
}

# AWS sends a confirmation email first - the subscription is active after you click the link.
resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alarms.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# Settings the server reads at setup time (not secret, so plain String parameters).
resource "aws_ssm_parameter" "alert_topic_arn" {
  name  = "/apl-temp/alert_topic_arn"
  type  = "String"
  value = aws_sns_topic.alarms.arn
}

# HTTPS needs a name, not a bare IP. sslip.io is a free public DNS service where
# 56-228-124-110.sslip.io always points to 56.228.124.110 - no domain to buy.
locals {
  hostname = "${replace(aws_eip.web.public_ip, ".", "-")}.sslip.io"
}

# Ansible reads this and gets a Let's Encrypt certificate for the name in it.
resource "aws_ssm_parameter" "public_url" {
  name  = "/apl-temp/public_url"
  type  = "String"
  value = "https://${local.hostname}"
}

# ---------- Permissions for the server (IAM role) ----------

# The server gets permissions through a role instead of stored access keys.
resource "aws_iam_role" "server" {
  name = "apl-temp-server"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

# Only what it needs: read its own settings from Parameter Store...
resource "aws_iam_role_policy" "read_api_key" {
  name = "read-app-settings"
  role = aws_iam_role.server.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = "ssm:GetParameter"
      Resource = [
        aws_ssm_parameter.api_key.arn,
        aws_ssm_parameter.alert_topic_arn.arn,
        aws_ssm_parameter.public_url.arn,
      ]
    }]
  })
}

# ...and send alarm emails, only to its own topic.
resource "aws_iam_role_policy" "send_alarms" {
  name = "send-alarm-emails"
  role = aws_iam_role.server.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "sns:Publish"
      Resource = aws_sns_topic.alarms.arn
    }]
  })
}

data "aws_caller_identity" "me" {}

# Use Claude on Bedrock (step 5). Only inference - it can't change any Bedrock settings.
resource "aws_iam_role_policy" "bedrock" {
  name = "use-claude-on-bedrock"
  role = aws_iam_role.server.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # Claude Haiku 4.5 through the EU inference profile (InvokeModel endpoint).
        # The profile forwards to the model in several EU regions, so both ARNs are needed.
        Sid    = "ClaudeHaikuEU"
        Effect = "Allow"
        Action = "bedrock:InvokeModel"
        Resource = [
          "arn:aws:bedrock:${var.region}:${data.aws_caller_identity.me.account_id}:inference-profile/eu.anthropic.claude-haiku-4-5-*",
          "arn:aws:bedrock:eu-*::foundation-model/anthropic.claude-haiku-4-5-*",
        ]
      },
      {
        # Newer endpoint for Claude 4.7+ models (e.g. Haiku 5.5) once the account gets access.
        Sid      = "ClaudeMantle"
        Effect   = "Allow"
        Action   = "bedrock-mantle:CreateInference"
        Resource = "*"
      },
    ]
  })
}

# Lets you open a shell from the AWS console (Session Manager) as a backup to SSH.
resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.server.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "server" {
  name = "apl-temp-server"
  role = aws_iam_role.server.name
}

# ---------- The server ----------

resource "aws_key_pair" "ssh" {
  key_name   = "apl-temp"
  public_key = file(pathexpand(var.ssh_public_key_path))
}

resource "aws_instance" "web" {
  ami                    = data.aws_ssm_parameter.al2023.value
  instance_type          = var.instance_type
  key_name               = aws_key_pair.ssh.key_name
  vpc_security_group_ids = [aws_security_group.web.id]
  iam_instance_profile   = aws_iam_instance_profile.server.name

  # First boot: install Ansible, download the repo, run the playbook (same idea as level 3).
  user_data = templatefile("${path.module}/user-data.sh.tftpl", {
    repo_url = var.repo_url
    region   = var.region
  })
  user_data_replace_on_change = true

  root_block_device {
    volume_size = 8
    volume_type = "gp3"
    encrypted   = true
  }

  # IMDSv2: safer way for the server to get its role credentials.
  metadata_options {
    http_tokens = "required"
  }

  tags = { Name = "apl-temp-web" }

  # A newer AMI appears every few weeks - don't rebuild the server just for that.
  lifecycle {
    ignore_changes = [ami]
  }
}

# Fixed public IP: the ESP32 has this address built in, so it must never change.
resource "aws_eip" "web" {
  instance = aws_instance.web.id
  domain   = "vpc"
  tags     = { Name = "apl-temp-web" }
}
