# ecs.tf
# The compute tier: an ECS Fargate service running the app container in the
# PRIVATE subnets. It pulls its image out through the NAT gateway, reads the
# database credentials from Secrets Manager, and streams logs to CloudWatch.

variable "container_image" {
  description = "Container image the app runs"
  type        = string
  # A simple public web server for now (no Docker build needed on your laptop).
  default = "public.ecr.aws/nginx/nginx:latest"
}

variable "desired_count" {
  description = "How many copies of the app task to run"
  type        = number
  default     = 1
}

# --- CloudWatch log group: where the container's logs land ---
resource "aws_cloudwatch_log_group" "app" {
  name              = "/ecs/${var.project_name}"
  retention_in_days = 7
}

# --- ECS cluster: the logical home your tasks run in ---
resource "aws_ecs_cluster" "main" {
  name = "${var.project_name}-cluster"
}

# --- Execution role: the identity ECS uses to START the task ---
#     (pull the image, write logs, fetch the DB secret).
data "aws_iam_policy_document" "ecs_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ecs_execution" {
  name               = "${var.project_name}-ecs-execution-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume.json
}

# AWS-managed policy: lets ECS pull images from ECR and write to CloudWatch Logs.
resource "aws_iam_role_policy_attachment" "ecs_execution" {
  role       = aws_iam_role.ecs_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# Least-privilege: allow reading ONLY our database secret.
data "aws_iam_policy_document" "ecs_secret" {
  statement {
    sid       = "ReadDbSecret"
    effect    = "Allow"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.db.arn]
  }
}

resource "aws_iam_role_policy" "ecs_secret" {
  name   = "${var.project_name}-ecs-secret-access"
  role   = aws_iam_role.ecs_execution.id
  policy = data.aws_iam_policy_document.ecs_secret.json
}

# --- Task definition: the blueprint for the container ---
resource "aws_ecs_task_definition" "app" {
  family                   = "${var.project_name}-task"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc" # required for Fargate
  cpu                      = "256"    # 0.25 vCPU
  memory                   = "512"    # 512 MB
  execution_role_arn       = aws_iam_role.ecs_execution.arn

  container_definitions = jsonencode([
    {
      name      = "app"
      image     = var.container_image
      essential = true

      portMappings = [
        { containerPort = var.container_port, protocol = "tcp" }
      ]

      # Inject the DB credentials from Secrets Manager as environment variables.
      # (A real app would read these to connect to the database. nginx ignores
      # them, but this proves the app tier CAN securely reach the credentials.)
      secrets = [
        { name = "DB_HOST", valueFrom = "${aws_secretsmanager_secret.db.arn}:host::" },
        { name = "DB_PORT", valueFrom = "${aws_secretsmanager_secret.db.arn}:port::" },
        { name = "DB_NAME", valueFrom = "${aws_secretsmanager_secret.db.arn}:dbname::" },
        { name = "DB_USER", valueFrom = "${aws_secretsmanager_secret.db.arn}:username::" },
        { name = "DB_PASSWORD", valueFrom = "${aws_secretsmanager_secret.db.arn}:password::" },
      ]

      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.app.name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "app"
        }
      }
    }
  ])
}

# --- ECS service: keeps the desired number of tasks running in private subnets ---
resource "aws_ecs_service" "app" {
  name            = "${var.project_name}-service"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.app.arn
  desired_count   = var.desired_count
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = aws_subnet.private[*].id    # runs in the PRIVATE tier
    security_groups  = [aws_security_group.ecs.id] # the ECS security group
    assign_public_ip = false                       # no public IP; egress via NAT
  }

  # Register the running tasks with the load balancer's target group (Phase 5).
  load_balancer {
    target_group_arn = aws_lb_target_group.app.arn
    container_name   = "app"
    container_port   = var.container_port
  }

  # Give a task time to start before the ALB health check judges it.
  health_check_grace_period_seconds = 60

  # The listener must exist before the service registers its targets.
  depends_on = [aws_lb_listener.http]
}

output "ecs_cluster_name" {
  description = "Name of the ECS cluster"
  value       = aws_ecs_cluster.main.name
}

output "ecs_service_name" {
  description = "Name of the ECS service"
  value       = aws_ecs_service.app.name
}
