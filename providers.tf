# Providers pre-mirrored into the image at /providers.
#
# Every version is pinned exactly, to a release published on or before
# 2026-11-15, three weeks before the HashiCorp CI compromise of 2026-12-04/05
# (HCSEC-2026-64). Do not loosen these to ranges, and do not bump to a release
# newer than that cutoff until HashiCorp has closed the incident.
#
# Only provider versions in this mirror can be installed from
# registry.terraform.io at runtime (see terraform.rc), so configurations must
# use constraints compatible with these. Add or remove providers here and
# rebuild the image; each extra provider adds to image size (aws and google
# are the largest).
terraform {
  required_providers {
    # Clouds
    aws = {
      source  = "hashicorp/aws"
      version = "6.73.0"
    }
    google = {
      source  = "hashicorp/google"
      version = "8.11.0"
    }

    # Platforms
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "5.29.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "3.5.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "3.3.0"
    }
    vault = {
      source  = "hashicorp/vault"
      version = "5.13.0"
    }
    zitadel = {
      source  = "zitadel/zitadel"
      version = "3.8.7"
    }
    synology = {
      source  = "synology-community/synology"
      version = "0.6.11"
    }

    # Utilities
    archive = {
      source  = "hashicorp/archive"
      version = "2.8.1"
    }
    cloudinit = {
      source  = "hashicorp/cloudinit"
      version = "2.4.1"
    }
    external = {
      source  = "hashicorp/external"
      version = "2.4.2"
    }
    http = {
      source  = "hashicorp/http"
      version = "3.6.3"
    }
    local = {
      source  = "hashicorp/local"
      version = "2.9.1"
    }
    null = {
      source  = "hashicorp/null"
      version = "3.3.2"
    }
    random = {
      source  = "hashicorp/random"
      version = "3.9.1"
    }
    time = {
      source  = "hashicorp/time"
      version = "0.14.2"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "4.4.2"
    }
  }
}
