#!/usr/bin/env bash
#
# Install the AppSignal standalone agent on the Superset host (Debian/Ubuntu).
#
# Follows https://docs.appsignal.com/standalone-agent/installation/linux-package.html
# but replaces the deprecated `apt-key add` with a dearmored keyring in
# /usr/share/keyrings plus a `signed-by=` entry in the sources list, which is the
# supported approach on Debian 11+ / Ubuntu 22.04+ where apt-key is gone.
#
# Usage:
#   sudo APPSIGNAL_PUSH_API_KEY=xxxx ./install-appsignal-agent.sh
#
# Optional environment variables:
#   APPSIGNAL_APP_NAME      default: superset
#   APPSIGNAL_ENVIRONMENT   default: production
#   APPSIGNAL_HOSTNAME      default: the machine's hostname
#   CODENAME                override the detected distro codename

set -euo pipefail

KEYRING=/usr/share/keyrings/appsignal-agent-archive-keyring.gpg
SOURCES=/etc/apt/sources.list.d/appsignal_agent.list
CONF=/etc/appsignal-agent.conf

APP_NAME=${APPSIGNAL_APP_NAME:-superset}
ENVIRONMENT=${APPSIGNAL_ENVIRONMENT:-production}
AGENT_HOSTNAME=${APPSIGNAL_HOSTNAME:-$(hostname)}

die() { echo "error: $*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "run this as root (sudo $0)"
command -v apt-get >/dev/null || die "this script only supports Debian/Ubuntu (apt-get not found)"
[ -n "${APPSIGNAL_PUSH_API_KEY:-}" ] || die "APPSIGNAL_PUSH_API_KEY is not set"

# --- 1. detect distro -------------------------------------------------------
. /etc/os-release
case "${ID:-}" in
  ubuntu) DISTRO=ubuntu ;;
  debian) DISTRO=debian ;;
  *)
    # Mint, Pop!_OS, Raspbian etc. — fall back to whatever they derive from
    case "${ID_LIKE:-}" in
      *ubuntu*) DISTRO=ubuntu ;;
      *debian*) DISTRO=debian ;;
      *) die "unsupported distro: ${ID:-unknown}" ;;
    esac
    ;;
esac

CODENAME=${CODENAME:-${VERSION_CODENAME:-${UBUNTU_CODENAME:-}}}
[ -n "$CODENAME" ] || die "could not detect the distro codename; re-run with CODENAME=<codename>"

# packagecloud does not carry every codename. Probe, and fall back to the
# newest LTS that is published rather than writing a repo that 404s on update.
repo_has() {
  curl -fsSL -o /dev/null "https://packagecloud.io/appsignal/agent/$DISTRO/dists/$1/Release"
}

if ! repo_has "$CODENAME"; then
  echo "warn: appsignal has no $DISTRO/$CODENAME repo, looking for a fallback..." >&2
  if [ "$DISTRO" = ubuntu ]; then FALLBACKS="noble jammy focal"; else FALLBACKS="bookworm bullseye"; fi
  for c in $FALLBACKS; do
    if repo_has "$c"; then
      echo "warn: using $DISTRO/$c packages instead" >&2
      CODENAME=$c
      break
    fi
  done
  repo_has "$CODENAME" || die "no usable appsignal repo found for $DISTRO"
fi

echo "==> installing for $DISTRO/$CODENAME"

# --- 2. prerequisites -------------------------------------------------------
apt-get update -qq
apt-get install -y --no-install-recommends curl gnupg apt-transport-https ca-certificates

# --- 3. signing key (apt-key replacement) -----------------------------------
# apt-key is deprecated/removed; dearmor the key into its own keyring and scope
# it to this repo only via signed-by, so it can't sign packages from anywhere else.
echo "==> installing signing key to $KEYRING"
curl -fsSL https://packagecloud.io/appsignal/agent/gpgkey \
  | gpg --dearmor --yes --output "$KEYRING"
chmod 0644 "$KEYRING"

# --- 4. apt source ----------------------------------------------------------
echo "==> writing $SOURCES"
cat > "$SOURCES" <<EOF
deb [signed-by=$KEYRING] https://packagecloud.io/appsignal/agent/$DISTRO/ $CODENAME main
deb-src [signed-by=$KEYRING] https://packagecloud.io/appsignal/agent/$DISTRO/ $CODENAME main
EOF
chmod 0644 "$SOURCES"

# --- 5. install -------------------------------------------------------------
echo "==> installing appsignal-agent"
apt-get update -qq
apt-get install -y appsignal-agent

# --- 6. configure -----------------------------------------------------------
if [ -f "$CONF" ]; then
  cp -a "$CONF" "$CONF.bak.$(date +%Y%m%d%H%M%S)"
  echo "==> backed up existing $CONF"
fi

echo "==> writing $CONF"
# NB: the key is `app_env`, not `environment` as the docs example shows. Current
# agent versions reject the latter with "Required environment variable
# 'APPSIGNAL_APP_ENV' not present" and refuse to start.
cat > "$CONF" <<EOF
push_api_key = "$APPSIGNAL_PUSH_API_KEY"
app_name = "$APP_NAME"
app_env = "$ENVIRONMENT"
hostname = "$AGENT_HOSTNAME"
EOF
chmod 0600 "$CONF"   # contains the push API key

# --- 7. start ---------------------------------------------------------------
echo "==> starting appsignal-agent"
systemctl enable appsignal-agent
systemctl restart appsignal-agent
sleep 2
systemctl --no-pager --full status appsignal-agent || true

echo
echo "Done. Host metrics should appear in AppSignal for app '$APP_NAME' ($ENVIRONMENT) as host '$AGENT_HOSTNAME'."
echo "Logs: journalctl -u appsignal-agent -f"
