# Account security: EC2 may only be used by administrators who logged in with MFA.
#
# The Administrators group itself already exists (made by hand in the console, with
# AdministratorAccess). Terraform only adds this extra rule to it.
#
#   Request to EC2 -> Allow: AdministratorAccess
#                  -> Deny:  this policy, if the login had no MFA
#                     An explicit Deny always wins over an Allow.
#
# BoolIfExists (not Bool): a plain access key carries no MFA field at all.
# "IfExists" treats a missing field as "no MFA", so those requests are denied too.
#
# The APL server is not affected: it uses its own IAM role, not this group.

resource "aws_iam_policy" "require_mfa_for_ec2" {
  name        = "RequireMFAForEC2"
  description = "Deny all EC2 actions unless signed in with MFA"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "DenyEC2WithoutMFA"
      Effect   = "Deny"
      Action   = "ec2:*"
      Resource = "*"
      Condition = {
        BoolIfExists = { "aws:MultiFactorAuthPresent" = "false" }
      }
    }]
  })
}

resource "aws_iam_group_policy_attachment" "admins_require_mfa_for_ec2" {
  group      = var.admin_group
  policy_arn = aws_iam_policy.require_mfa_for_ec2.arn
}
