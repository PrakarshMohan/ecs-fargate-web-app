# security_groups.tf
# The layered firewall. Where route tables (Phase 1) control which SUBNETS reach
# the internet, security groups control which RESOURCES may talk to each other.
#
# The chain: internet -> ALB -> Fargate -> RDS.
# Each tier accepts traffic ONLY from the tier directly in front of it.

# Ports the app and database listen on (declared here to keep this phase self-contained).
variable "container_port" {
  description = "Port the app container listens on"
  type        = number
  default     = 80
}

variable "db_port" {
  description = "Port the database listens on (5432 = PostgreSQL)"
  type        = number
  default     = 5432
}

# --- ALB security group: the ONLY group open to the internet ---
resource "aws_security_group" "alb" {
  name        = "${var.project_name}-alb-sg"
  description = "Allow HTTP from the internet to the load balancer"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "HTTP from anywhere on the internet"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Allow all outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1" # -1 means "any protocol"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.project_name}-alb-sg" }
}

# --- ECS task security group: accepts traffic ONLY from the ALB ---
resource "aws_security_group" "ecs" {
  name        = "${var.project_name}-ecs-sg"
  description = "Allow app traffic from the ALB to the Fargate tasks"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "App traffic from the ALB only"
    from_port       = var.container_port
    to_port         = var.container_port
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id] # <- references the ALB's SG, not an IP range
  }

  egress {
    description = "Allow all outbound (pull image from ECR, reach RDS, Secrets, logs)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.project_name}-ecs-sg" }
}

# --- RDS security group: accepts DB traffic ONLY from the ECS tasks ---
resource "aws_security_group" "rds" {
  name        = "${var.project_name}-rds-sg"
  description = "Allow database traffic from the Fargate tasks only"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "Database port from the ECS tasks only"
    from_port       = var.db_port
    to_port         = var.db_port
    protocol        = "tcp"
    security_groups = [aws_security_group.ecs.id] # <- references the ECS SG
  }

  egress {
    description = "Allow all outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.project_name}-rds-sg" }
}
