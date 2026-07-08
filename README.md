# Three-Tier Web App on ECS Fargate

A containerized web application on AWS, deployed the way a production system would
be: across a custom VPC with **public, private, and isolated subnets**, where each
tier can only talk to the tier next to it. The app runs on **ECS Fargate** behind
an **Application Load Balancer**, with a **PostgreSQL RDS** database locked away in
isolated subnets and its credentials held in **Secrets Manager**.

Every piece of infrastructure is defined as code with Terraform.

Built in the `ap-south-1` (Mumbai) region.

---

## Architecture

![Architecture diagram](images/architecture.png)

**Flow in words:** a request from the internet reaches the Application Load
Balancer in the public subnets. The ALB forwards it to an ECS Fargate task running
in the private subnets (no public IP). That task can reach the RDS database in the
isolated subnets, and reads its database credentials from Secrets Manager. The
task pulls its container image and reaches AWS services outbound through a NAT
Gateway. Logs stream to CloudWatch.

The security model has two independent layers working together:

- **Routing** decides which subnets can reach the internet: public subnets route
  to an Internet Gateway, private subnets route outbound-only through a NAT
  Gateway, and isolated subnets have no internet route at all.
- **Security groups** decide which resources can talk to each other, chained by
  reference: the internet may reach only the ALB, the ALB may reach only the
  Fargate tasks, and the tasks may reach only the database.

---

## The app, live

The nginx container served through the load balancer:

![App running](images/app-live.png)

---

## AWS services used

| Service           | Role                                                        |
|-------------------|-------------------------------------------------------------|
| VPC               | Custom network with public / private / isolated subnets     |
| Internet Gateway  | Internet access for the public tier                         |
| NAT Gateway       | Outbound-only internet for the private tier                 |
| Application Load Balancer | Public entry point; forwards to the app tasks       |
| ECS Fargate       | Runs the app container (serverless containers)              |
| Amazon RDS        | PostgreSQL database in the isolated tier                    |
| Secrets Manager   | Stores the database credentials (never in code)             |
| IAM               | Least-privilege execution role for the tasks                |
| CloudWatch Logs   | Application logs                                             |
| Terraform         | Provisions all of the above as code                         |

---

## Repository structure

```
.
├── main.tf              # Terraform + AWS provider config, default tags
├── variables.tf         # Region, project name, VPC CIDR
├── network.tf           # VPC, subnets (3 tiers x 2 AZs), IGW, NAT, route tables
├── security_groups.tf   # ALB -> ECS -> RDS chained firewall
├── rds.tf               # PostgreSQL database + Secrets Manager credentials
├── ecs.tf               # ECS cluster, task definition, service, IAM, logging
├── alb.tf               # Load balancer, target group, listener
└── outputs.tf           # VPC ID, subnet IDs, ALB URL, etc.
```

---

## Design decisions

**Why three subnet tiers (public / private / isolated)?**
Defence in depth. The load balancer is the only thing exposed to the internet.
The app has no public IP and is only reachable via the load balancer. The database
has no internet route at all and is only reachable from the app. Breaching one tier
does not grant access to the next.

**Why isolate the database at the routing layer, not just with a firewall?**
The isolated subnets use a route table with no Internet Gateway or NAT route, so
the database physically cannot reach or be reached by the internet, independent of
any security group rule. That is isolation enforced two different ways.

**Why chain security groups by reference instead of by IP?**
Fargate tasks receive dynamic private IPs that change on every restart. Each
security group allows traffic from the *security group* in front of it rather than
from fixed IP addresses, so the rules keep working no matter how tasks scale or
restart.

**Why ECS Fargate rather than EC2?**
Fargate runs the containers without any servers to manage, patch, or scale. It
suits a small web app well and keeps the operational surface minimal.

**Why Secrets Manager for the database password?**
The password is generated randomly (no human ever picks or sees it) and stored in
Secrets Manager. The ECS task reads it at runtime through a least-privilege IAM
policy scoped to that one secret. Credentials never appear in the application code.

**Why a NAT Gateway?**
The app tasks live in private subnets but still need outbound access to pull their
container image and reach AWS APIs. The NAT Gateway allows outbound traffic while
blocking any inbound connection from the internet.

---

## Deploying it yourself

Prerequisites: an AWS account, the AWS CLI configured, and Terraform installed.

```bash
terraform init
terraform plan
terraform apply
```

After apply, open the `alb_url` output in a browser to reach the app. To remove
everything (recommended when idle, since the NAT Gateway, RDS, and ALB bill per
hour):

```bash
terraform destroy
```

Because the whole stack is Infrastructure as Code, it can be destroyed and rebuilt
identically in a few minutes.

---

## Possible enhancements

- Add an HTTPS listener with an ACM certificate (the app currently serves HTTP).
- Enable Multi-AZ on RDS for database high availability.
- Add ECS service auto-scaling based on CPU or request count.
- Replace the placeholder nginx image with a custom application that reads from the
  database.
- Use VPC endpoints instead of a NAT Gateway to reduce cost and keep traffic on the
  AWS network.
- Add a CI/CD pipeline (e.g. GitHub Actions) to run `fmt`, `validate`, and `plan`.
