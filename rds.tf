# rds.tf
# The database tier: a PostgreSQL RDS instance living in the ISOLATED subnets,
# reachable only by the app (via the rds security group), with its password
# generated automatically and stored in Secrets Manager — never in code.

variable "db_name" {
  description = "Name of the initial database"
  type        = string
  default     = "appdb"
}

variable "db_username" {
  description = "Master username for the database"
  type        = string
  default     = "appadmin"
}

# --- DB subnet group: tells RDS WHICH subnets it may live in (the isolated ones) ---
resource "aws_db_subnet_group" "main" {
  name       = "${var.project_name}-db-subnet-group"
  subnet_ids = aws_subnet.isolated[*].id # both isolated subnets (RDS needs 2 AZs)

  tags = { Name = "${var.project_name}-db-subnet-group" }
}

# --- Generate a strong random password (so no human ever picks or sees it) ---
resource "random_password" "db" {
  length  = 20
  special = true
  # Exclude characters RDS disallows in passwords (/, @, ", and space).
  override_special = "!#$%&*()-_=+[]{}"
}

# --- Secrets Manager: securely store the credentials for the app to read ---
resource "aws_secretsmanager_secret" "db" {
  name = "${var.project_name}-db-credentials"
  # 0 = delete immediately on destroy (so daily destroy/apply cycles stay clean).
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "db" {
  secret_id = aws_secretsmanager_secret.db.id
  secret_string = jsonencode({
    username = var.db_username
    password = random_password.db.result
    host     = aws_db_instance.main.address
    port     = var.db_port
    dbname   = var.db_name
  })
}

# --- The RDS PostgreSQL instance ---
resource "aws_db_instance" "main" {
  identifier     = "${var.project_name}-db"
  engine         = "postgres"
  engine_version = "16"
  instance_class = "db.t3.micro" # smallest/cheapest, fine for a learning project

  allocated_storage = 20
  storage_type      = "gp3"
  storage_encrypted = true # encryption at rest

  db_name  = var.db_name
  username = var.db_username
  password = random_password.db.result # the generated password

  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.rds.id] # only the ECS tasks can reach it
  publicly_accessible    = false                       # never exposed to the internet

  multi_az = false # single-AZ to control cost while learning; set true for the standby

  # These let `terraform destroy` remove the DB cleanly (fine for a learning project).
  skip_final_snapshot = true
  deletion_protection = false

  tags = { Name = "${var.project_name}-db" }
}

output "db_endpoint" {
  description = "The RDS connection endpoint (hostname)"
  value       = aws_db_instance.main.address
}

output "db_secret_name" {
  description = "Secrets Manager secret holding the DB credentials"
  value       = aws_secretsmanager_secret.db.name
}
