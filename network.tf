# network.tf
# The three-tier network. Everything else in the project lives inside this VPC.
#
#   PUBLIC   subnets -> internet-facing (Load Balancer). Route to Internet Gateway.
#   PRIVATE  subnets -> the app (Fargate). Outbound only, via NAT Gateway.
#   ISOLATED subnets -> the database (RDS). No internet route at all.
#
# Two of each, spread across two Availability Zones for resilience.

# Look up the Availability Zones available in this region.
data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  # Use the first two AZs in the region (e.g. ap-south-1a, ap-south-1b).
  azs = slice(data.aws_availability_zones.available.names, 0, 2)

  public_subnet_cidrs   = ["10.0.0.0/24", "10.0.1.0/24"]
  private_subnet_cidrs  = ["10.0.10.0/24", "10.0.11.0/24"]
  isolated_subnet_cidrs = ["10.0.20.0/24", "10.0.21.0/24"]
}

# --- The VPC: the private network that contains everything ---
resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true # needed for RDS endpoints and service discovery
  enable_dns_hostnames = true

  tags = { Name = "${var.project_name}-vpc" }
}

# --- Internet Gateway: the VPC's single door to the public internet ---
resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${var.project_name}-igw" }
}

# --- PUBLIC subnets: hold internet-facing resources (the Load Balancer) ---
resource "aws_subnet" "public" {
  count                   = 2
  vpc_id                  = aws_vpc.main.id
  cidr_block              = local.public_subnet_cidrs[count.index]
  availability_zone       = local.azs[count.index]
  map_public_ip_on_launch = true

  tags = { Name = "${var.project_name}-public-${local.azs[count.index]}" }
}

# --- PRIVATE subnets: hold the app (Fargate tasks). No inbound from internet ---
resource "aws_subnet" "private" {
  count             = 2
  vpc_id            = aws_vpc.main.id
  cidr_block        = local.private_subnet_cidrs[count.index]
  availability_zone = local.azs[count.index]

  tags = { Name = "${var.project_name}-private-${local.azs[count.index]}" }
}

# --- ISOLATED subnets: hold the database. No internet route at all ---
resource "aws_subnet" "isolated" {
  count             = 2
  vpc_id            = aws_vpc.main.id
  cidr_block        = local.isolated_subnet_cidrs[count.index]
  availability_zone = local.azs[count.index]

  tags = { Name = "${var.project_name}-isolated-${local.azs[count.index]}" }
}

# --- NAT Gateway: lets PRIVATE subnets reach OUT (e.g. pull container images),
#     while blocking the internet from reaching IN. Needs a public IP (EIP).
#     NOTE: this is the ~$1/day resource. Destroy when idle. ---
resource "aws_eip" "nat" {
  domain = "vpc"
  tags   = { Name = "${var.project_name}-nat-eip" }
}

resource "aws_nat_gateway" "nat" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public[0].id # the NAT itself lives in a public subnet
  tags          = { Name = "${var.project_name}-nat" }

  depends_on = [aws_internet_gateway.igw]
}

# --- Route table for PUBLIC subnets: send all internet traffic to the IGW ---
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0" # "anywhere on the internet"
    gateway_id = aws_internet_gateway.igw.id
  }

  tags = { Name = "${var.project_name}-public-rt" }
}

resource "aws_route_table_association" "public" {
  count          = 2
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# --- Route table for PRIVATE subnets: send internet traffic to the NAT ---
resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.nat.id
  }

  tags = { Name = "${var.project_name}-private-rt" }
}

resource "aws_route_table_association" "private" {
  count          = 2
  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private.id
}

# --- Route table for ISOLATED subnets: NO internet route (local traffic only) ---
resource "aws_route_table" "isolated" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${var.project_name}-isolated-rt" }
}

resource "aws_route_table_association" "isolated" {
  count          = 2
  subnet_id      = aws_subnet.isolated[count.index].id
  route_table_id = aws_route_table.isolated.id
}
