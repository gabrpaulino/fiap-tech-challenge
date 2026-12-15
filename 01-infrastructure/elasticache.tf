resource "aws_security_group" "toggle_master_cache_sg" {
  name        = "toggle-master-cache-sg"
  description = "Security group for ElastiCache cluster"
  vpc_id = aws_vpc.this.id
  ingress {
    cidr_blocks = [aws_vpc.this.cidr_block] # Restricting access to the VPC CIDR block
    from_port   = 6379
    to_port     = 6379
    protocol    = "tcp"
  }
  egress {
    cidr_blocks = ["0.0.0.0/0"]
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
  }
}

resource "aws_elasticache_subnet_group" "toggle_master_cache" {
  name       = "toggle-master-cache-subnets"
  subnet_ids = [for subnet in aws_subnet.private : subnet.id]

  tags = {
    Name        = "toggle-master-cache-subnets"
    Environment = "development"
    Terraform   = "true"
  }
}

resource "aws_elasticache_cluster" "this" {
  cluster_id         = "toggle-master-cache"
  node_type          = "cache.t4g.micro"
  num_cache_nodes    = 1
  engine             = "redis"
  engine_version     = "6.2"
  security_group_ids = [aws_security_group.toggle_master_cache_sg.id]
  subnet_group_name  = aws_elasticache_subnet_group.toggle_master_cache.name
}