# alb.tf
# The public entry point. The Application Load Balancer lives in the PUBLIC
# subnets, accepts web traffic from the internet, and forwards it to the
# Fargate tasks running in the PRIVATE subnets.

# --- The load balancer itself (public subnets + ALB security group) ---
resource "aws_lb" "main" {
  name               = "${var.project_name}-alb"
  load_balancer_type = "application"
  subnets            = aws_subnet.public[*].id     # spans both public subnets
  security_groups    = [aws_security_group.alb.id] # only allows inbound port 80
}

# --- Target group: the pool of app tasks the ALB forwards to ---
# target_type = "ip" because each Fargate task gets its own IP (awsvpc mode).
resource "aws_lb_target_group" "app" {
  name        = "${var.project_name}-tg"
  port        = var.container_port
  protocol    = "HTTP"
  vpc_id      = aws_vpc.main.id
  target_type = "ip"

  # The ALB pings this path on each task; a task must return 200 to be "healthy"
  # and receive traffic.
  health_check {
    path                = "/"
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

# --- Listener: the ALB listens on port 80 and forwards to the target group ---
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.main.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}

output "alb_url" {
  description = "Public URL of the app — open this in a browser"
  value       = "http://${aws_lb.main.dns_name}"
}
