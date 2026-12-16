output "cluster_name" {
  value = aws_eks_cluster.this.name
}

output "cluster_endpoint" {
  value = aws_eks_cluster.this.endpoint
}

output "cluster_certificate_authority_data" {
  value = aws_eks_cluster.this.certificate_authority[0].data
}

output "cluster_security_group_id" {
  description = "EKS 가 만든 클러스터 보안 그룹. LB Controller 가 NLB 규칙을 이 그룹에 넣는다"
  value       = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
}

output "node_groups" {
  description = "노드그룹 이름 => 서브넷, 라벨, taint"
  value = {
    for k, ng in aws_eks_node_group.this : k => {
      subnet_ids = ng.subnet_ids
      labels     = ng.labels
      taints     = [for t in ng.taint : "${t.key}=${t.value}:${t.effect}"]
    }
  }
}

output "addons" {
  value = sort(concat(keys(aws_eks_addon.before_nodes), keys(aws_eks_addon.after_nodes)))
}

output "node_role_security_group_ids" {
  description = "노드그룹 이름 => 시작 템플릿에 더 붙인 역할 보안 그룹 (없으면 null, 그 노드는 RDS 에 닿지 않는다)"
  value       = { for k in keys(var.node_groups) : k => lookup(var.node_role_security_group_ids, k, null) }
}

output "namespace_editors" {
  description = "IAM 주체 => Edit 권한이 걸린 네임스페이스"
  value       = { for arn, a in aws_eks_access_policy_association.namespace_editor : arn => a.access_scope[0].namespaces }
}
