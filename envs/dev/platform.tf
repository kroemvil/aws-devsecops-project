# Container platform (ECR, ALB, ECS Fargate) running our app

variable "app_version" {
  description = "Image tag to deploy (ECR tags are immutable, so bump it for every new build)"
  type        = string
  default     = "v1"
}

# The secret is created by hand with the CLI, so its value never enters Terraform state.
# Terraform only looks up its ARN.
data "aws_secretsmanager_secret" "app_key" {
  name = "${local.name}/app-secret-key"
}

module "ecr" {
  source = "../../modules/ecr"

  name         = "${local.name}-app"
  force_delete = true # dev only: lets destroy remove the repo with images
}

module "alb" {
  source = "../../modules/alb"

  name              = local.name
  vpc_id            = module.vpc.vpc_id
  vpc_cidr          = module.vpc.vpc_cidr_block
  public_subnet_ids = module.vpc.public_subnet_ids
  container_port    = 8000
  health_check_path = "/health"
}

module "ecs" {
  source = "../../modules/ecs"

  name                  = local.name
  region                = var.region
  vpc_id                = module.vpc.vpc_id
  private_subnet_ids    = module.vpc.private_subnet_ids
  alb_security_group_id = module.alb.security_group_id
  target_group_arn      = module.alb.target_group_arn

  container_image = "${module.ecr.repository_url}:${var.app_version}"
  container_port  = 8000

  # 1 task for now: SQLite lives inside the container, so two tasks would each
  # have their own separate data. A shared database (RDS) removes this limit.
  desired_count = 1

  environment = {
    SESSION_COOKIE_SECURE = "false" # we only have HTTP for now; becomes true with HTTPS
  }
  secrets = {
    SECRET_KEY = data.aws_secretsmanager_secret.app_key.arn
  }

  depends_on = [module.alb]
}

output "app_url" {
  value = "http://${module.alb.dns_name}"
}

output "ecr_repository_url" {
  value = module.ecr.repository_url
}

output "ecs_cluster_name" {
  value = module.ecs.cluster_name
}

output "ecs_service_name" {
  value = module.ecs.service_name
}
