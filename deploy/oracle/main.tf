# One VM on Oracle Cloud's Always Free tier, in Israel, running hasalon.
#
# This is an OCI Resource Manager stack: zip this folder (see deploy/README.md),
# upload it under Developer Services -> Resource Manager -> Stacks, and Apply.
# Resource Manager fills in tenancy_ocid / compartment_ocid / region itself.
#
# It creates its own network, so there is nothing to click through first, and
# it opens the firewall ports in the same pass, which is the step that most
# often leaves a fresh OCI box looking dead.
#
# The VM sets itself up on first boot (cloud-init.yaml -> bootstrap.sh) and
# then keeps itself deployed (hasalon-deploy.sh): `main` and `dev` are both
# built from GitHub and rebuilt within a minute of every push.

terraform {
  required_providers {
    oci = {
      source = "oracle/oci"
    }
  }
}

variable "tenancy_ocid" {}
variable "compartment_ocid" {}
variable "region" {}

variable "ssh_public_key" {
  description = "Public key allowed to SSH in as `ubuntu`. Empty uses the authorized_keys file packed into the stack zip."
  type        = string
  default     = ""
}

variable "shape" {
  description = "VM.Standard.A1.Flex (ARM, roomy) or VM.Standard.E2.1.Micro (AMD, 1 GB) if A1 says 'Out of host capacity'."
  type        = string
  default     = "VM.Standard.A1.Flex"
}

# The Always Free allowance for A1 is 4 OCPU / 24 GB in total. Half of it is
# far more than a handful of in-memory rooms need, and leaves the rest free.
variable "ocpus" {
  type    = number
  default = 2
}

variable "memory_in_gbs" {
  type    = number
  default = 12
}

provider "oci" {
  region = var.region
}

locals {
  is_flex = length(regexall("Flex$", var.shape)) > 0
  ssh_key = var.ssh_public_key != "" ? var.ssh_public_key : file("${path.module}/authorized_keys")

  # replace() strips CRs: these files are edited on Windows, and a shebang
  # ending in \r is "bad interpreter: No such file or directory".
  user_data = templatefile("${path.module}/cloud-init.yaml", {
    bootstrap = base64encode(replace(file("${path.module}/bootstrap.sh"), "\r", ""))
    deploy    = base64encode(replace(file("${path.module}/hasalon-deploy.sh"), "\r", ""))
    caddyfile = base64encode(replace(file("${path.module}/Caddyfile"), "\r", ""))
  })

  # 80/443 for the site, 8443 for the dev environment by IP. UDP is HTTP/3.
  open_ports = [
    { protocol = "6", port = 22 },
    { protocol = "6", port = 80 },
    { protocol = "6", port = 443 },
    { protocol = "17", port = 443 },
    { protocol = "6", port = 8443 },
    { protocol = "17", port = 8443 },
  ]
}

data "oci_identity_availability_domains" "ads" {
  compartment_id = var.tenancy_ocid
}

data "oci_core_images" "ubuntu" {
  compartment_id           = var.compartment_ocid
  operating_system         = "Canonical Ubuntu"
  operating_system_version = "24.04"
  shape                    = var.shape
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
}

resource "oci_core_vcn" "hasalon" {
  compartment_id = var.compartment_ocid
  cidr_blocks    = ["10.0.0.0/16"]
  display_name   = "hasalon"
  dns_label      = "hasalon"
}

resource "oci_core_internet_gateway" "hasalon" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.hasalon.id
  display_name   = "hasalon"
  enabled        = true
}

resource "oci_core_route_table" "hasalon" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.hasalon.id
  display_name   = "hasalon"

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_internet_gateway.hasalon.id
  }
}

resource "oci_core_security_list" "hasalon" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.hasalon.id
  display_name   = "hasalon"

  egress_security_rules {
    destination = "0.0.0.0/0"
    protocol    = "all"
  }

  # Path MTU discovery. Without it, large responses can stall for some ISPs.
  ingress_security_rules {
    protocol = "1"
    source   = "0.0.0.0/0"
    icmp_options {
      type = 3
      code = 4
    }
  }

  dynamic "ingress_security_rules" {
    for_each = [for p in local.open_ports : p if p.protocol == "6"]
    content {
      protocol = "6"
      source   = "0.0.0.0/0"
      tcp_options {
        min = ingress_security_rules.value.port
        max = ingress_security_rules.value.port
      }
    }
  }

  dynamic "ingress_security_rules" {
    for_each = [for p in local.open_ports : p if p.protocol == "17"]
    content {
      protocol = "17"
      source   = "0.0.0.0/0"
      udp_options {
        min = ingress_security_rules.value.port
        max = ingress_security_rules.value.port
      }
    }
  }
}

resource "oci_core_subnet" "hasalon" {
  compartment_id    = var.compartment_ocid
  vcn_id            = oci_core_vcn.hasalon.id
  cidr_block        = "10.0.0.0/24"
  display_name      = "hasalon"
  dns_label         = "pub"
  route_table_id    = oci_core_route_table.hasalon.id
  security_list_ids = [oci_core_security_list.hasalon.id]
}

resource "oci_core_instance" "hasalon" {
  availability_domain = data.oci_identity_availability_domains.ads.availability_domains[0].name
  compartment_id      = var.compartment_ocid
  display_name        = "hasalon"
  shape               = var.shape

  dynamic "shape_config" {
    for_each = local.is_flex ? [1] : []
    content {
      ocpus         = var.ocpus
      memory_in_gbs = var.memory_in_gbs
    }
  }

  create_vnic_details {
    subnet_id        = oci_core_subnet.hasalon.id
    assign_public_ip = true
    display_name     = "hasalon"
  }

  source_details {
    source_type             = "image"
    source_id               = data.oci_core_images.ubuntu.images[0].id
    boot_volume_size_in_gbs = 50
  }

  metadata = {
    ssh_authorized_keys = local.ssh_key
    user_data           = base64encode(local.user_data)
  }

  # A newer Ubuntu image appearing must not replace a running server.
  lifecycle {
    ignore_changes = [source_details[0].source_id, metadata]
  }
}

output "public_ip" {
  value = oci_core_instance.hasalon.public_ip
}

output "site" {
  value = "https://${replace(oci_core_instance.hasalon.public_ip, ".", "-")}.sslip.io"
}

output "site_by_ip" {
  value = "https://${oci_core_instance.hasalon.public_ip}"
}

output "dev_site" {
  value = "https://dev.${replace(oci_core_instance.hasalon.public_ip, ".", "-")}.sslip.io"
}

output "ssh" {
  value = "ssh ubuntu@${oci_core_instance.hasalon.public_ip}"
}

output "note" {
  value = "First boot builds both branches: allow ~10 minutes before the site answers. Progress: sudo tail -f /var/log/hasalon-bootstrap.log"
}
