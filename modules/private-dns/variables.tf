variable "zone_name" {
  description = "Private hosted zone name, e.g. talos-prod.internal."
  type        = string
}

variable "vpc_id" {
  description = "VPC the private zone is associated with."
  type        = string
}

variable "api_record_name" {
  description = "Label for the Kubernetes API record inside the zone."
  type        = string
  default     = "api"
}

variable "api_ips" {
  description = "Control plane private IPs the API record resolves to."
  type        = list(string)

  validation {
    condition     = length(var.api_ips) > 0
    error_message = "At least one control plane IP must be provided."
  }
}

variable "api_record_ttl" {
  description = "TTL in seconds for the API record. Kept short so node replacements propagate quickly."
  type        = number
  default     = 60
}

variable "common_tags" {
  description = "Common tags applied to all resources."
  type        = map(string)
  default     = {}
}
