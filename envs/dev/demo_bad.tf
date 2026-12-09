resource "aws_security_group" "demo_bad" {
  name_prefix = "demo-bad-"
  description = "Demo: intentionally insecure, never merge"
  vpc_id      = module.vpc.vpc_id

  ingress {
    description = "SSH from anywhere"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
}
