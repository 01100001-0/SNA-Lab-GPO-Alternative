# Optional: trigger the Route 2 probe (remote defrag + compliance audit) from Terraform.
# Run in an Administrator PowerShell:  terraform init ; terraform apply -auto-approve
terraform {
  required_providers {
    null = { source = "hashicorp/null" }
  }
}

variable "targets" {
  default = ["192.168.88.10", "192.168.88.11", "192.168.88.12", "192.168.88.13"]
}

variable "probe_url" {
  default = "https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/main/Q4-Route2-RemotePush/Invoke-RemotePolicyProbe.ps1"
}

resource "null_resource" "route2_probe" {
  triggers = { run = timestamp() }   # run again on every apply

  provisioner "local-exec" {
    interpreter = ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command"]
    command     = "& ([scriptblock]::Create((irm '${var.probe_url}'))) -Targets ${join(",", var.targets)} -NoScreenshot"
  }
}
