module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 21.0"

  name               = "toggle-master"
  kubernetes_version = "1.36"

  endpoint_public_access                   = true
  endpoint_private_access                  = true
  enable_cluster_creator_admin_permissions = true

  # Não habilita IRSA: o EBS CSI será associado via EKS Pod Identity.
  enable_irsa = false

  vpc_id     = aws_vpc.this.id
  subnet_ids = [for subnet in aws_subnet.private : subnet.id if subnet.availability_zone != "us-east-1e"]

  addons = {
    aws-ebs-csi-driver = {
      addon_version = "v1.68.0-eksbuild.1"
      pod_identity_association = [{
        role_arn        = aws_iam_role.ebs_csi.arn
        service_account = "ebs-csi-controller-sa"
      }]
      configuration_values = jsonencode({
        defaultStorageClass = { enabled = true }
        controller          = { nodeSelector = { workload = "application" } }
        node                = { hostNetwork = true }
      })
    }
    coredns = {}
    eks-pod-identity-agent = {
      before_compute = true
    }
    kube-proxy = {}
    vpc-cni = {
      before_compute = true
    }
  }

  # Grupo base para componentes do cluster e aplicações essenciais.
  eks_managed_node_groups = {
    system = {
      name           = "toggle-system"
      ami_type       = "AL2023_x86_64_STANDARD"
      capacity_type  = "SPOT"
      instance_types = ["t3.medium", "t3a.medium"]

      min_size     = 1
      max_size     = 2
      desired_size = 1

      labels = {
        workload = "system"
      }

      create_iam_role = true
    }

    workloads = {
      name           = "toggle-workloads"
      ami_type       = "AL2023_x86_64_STANDARD"
      capacity_type  = "SPOT"
      instance_types = ["t3.medium", "t3a.medium"]

      # Escala sob demanda quando houver Pods Pending por falta de capacidade.
      min_size     = 1
      max_size     = 7
      desired_size = 3

      labels = {
        workload = "application"
      }

      create_iam_role = true

      metadata_options = {
        http_endpoint               = "enabled"
        http_tokens                 = "required"
        http_put_response_hop_limit = 1
      }

      iam_role_additional_policies = {
        applications = aws_iam_policy.toggle_master_applications.arn
      }
    }
  }

  tags = {
    Name        = "toggle-master"
    Environment = "development"
    Terraform   = "true"
  }
}
