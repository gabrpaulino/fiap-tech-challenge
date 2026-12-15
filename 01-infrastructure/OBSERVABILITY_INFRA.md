# Infraestrutura de observabilidade no AWS Lab

O cluster utiliza um nó no grupo `system` e uma base de dois nós no grupo
`workloads` (máximo quatro). O máximo não provoca escalabilidade automática:
este projeto não instala Cluster Autoscaler. Novos nós aumentam o custo AWS.

A configuração proposta do add-on `aws-ebs-csi-driver` cria a StorageClass padrão, permitindo provisionar
os PVCs de Loki, Grafana e Prometheus. O driver e os volumes ficam sob a mesma
região do EKS. PVCs sem StorageClass explícita recebem a classe padrão, inclusive
os existentes ainda não vinculados; não é necessário excluí-los.

## Credenciais no laboratório

A `LabRole` existente é usada pelos nós. Ela não tem trust de Pod Identity/IRSA,
por isso o controlador EBS é agendado no grupo `workloads`, que permite IMDSv2
com hop limit 2. O grupo `system` permanece com hop limit 1. Esta opção permite
que outros pods no grupo workloads também acessem a role do nó; é uma adaptação
para o laboratório, não um modelo de isolamento IAM para produção. Fora do Lab,
use uma role restrita de EBS CSI com Pod Identity/IRSA e restaure hop limit 1.

## Operação

O módulo EKS ignora alterações de `desired_size` em grupos existentes. Mudar
apenas esse campo no Terraform não ativa nós. Para alterar capacidade, alinhe
os valores Terraform e execute `aws eks update-nodegroup-config` com o nome real
do grupo retornado por `aws eks list-nodegroups`. Depois revise o plano Terraform.

A escala para dois nós workloads foi aplicada via AWS CLI. O plano direcionado
ao grupo workloads e ao add-on EBS foi validado, mas seu apply foi bloqueado
pela revisão automática devido ao aumento do hop limit IMDS. O driver e a
StorageClass ainda não foram instalados. A configuração IMDS proposta requer
autorização explícita, pois amplia o acesso dos pods à LabRole. A simulação IAM
da LabRole retornou implicitDeny para criação de roles; uma alternativa é obter
com o administrador uma role restrita de EBS CSI.
Não aplique um plano completo sem revisá-lo, especialmente neste workspace que
contém alterações locais de infraestrutura e usa state local.

Verificação:

```bash
kubectl get nodes
kubectl get csidriver
kubectl get storageclass
kubectl -n kube-system get pods -l app=ebs-csi-controller
kubectl -n observability get pods,pvc
aws eks describe-addon --cluster-name toggle-master \
  --addon-name aws-ebs-csi-driver --region us-east-1 \
  --query 'addon.{status:status,health:health}'
```

Preserve o state local e publique `eks.tf` para manter os ajustes versionados.
