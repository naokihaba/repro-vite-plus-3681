#!/usr/bin/env bash
# Drive a Windows guest in UTM from macOS: start it, prepare SSH, and run the reproduction.
set -euo pipefail

VM_NAME="${WINVM_NAME:-}"
VM_USER="${WINVM_USER:-}"
VM_HOST="${WINVM_HOST:-}"
PUBLIC_KEY_FILE="${WINVM_KEY:-$HOME/.ssh/id_ed25519.pub}"
VP_VERSION="${WINVM_VP_VERSION:-latest}"
SERVE_PORT="${WINVM_PORT:-8000}"
REMOTE_DIR="repro-vite-plus-3681"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# LogLevel=ERROR hides the post-quantum key exchange warning of new OpenSSH clients.
SSH_OPTS=(-o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=5 -o LogLevel=ERROR)

die() { echo "error: $*" >&2; exit 1; }
need() { [ -n "${!1}" ] || die "set $1 ($2)"; }

usage() {
  cat <<'USAGE'
Usage: vm/winvm.sh <command>

Commands:
  up          Start the UTM virtual machine.
  bootstrap   Serve the guest setup script and wait until SSH works.
  ip          Print the IP address of the guest.
  ssh [cmd]   Open a shell in the guest, or run a command.
  run         Copy the reproduction to the guest and run it.
  down        Stop the UTM virtual machine.

Environment:
  WINVM_NAME        Name of the UTM virtual machine (up, down).
  WINVM_USER        Windows user name (bootstrap, ssh, run).
  WINVM_HOST        IP address of the guest. Default: found on the UTM shared network.
  WINVM_KEY         SSH public key file. Default: ~/.ssh/id_ed25519.pub
  WINVM_VP_VERSION  Vite+ version that bootstrap installs: a version, "latest", or "skip". Default: latest
  WINVM_PORT        Port of the temporary HTTP server. Default: 8000
USAGE
}

# UTM shared networking uses a bridge100-style interface on the host.
bridge_interface() {
  local iface
  for iface in $(ifconfig -l); do
    case "$iface" in
      bridge1*) ifconfig "$iface" | grep -q 'inet ' && { echo "$iface"; return; } ;;
    esac
  done
  die "no UTM shared network found. Start the virtual machine with 'Shared Network' first."
}

bridge_address() { ifconfig "$(bridge_interface)" | awk '/inet /{print $2; exit}'; }

# Neighbors of the host on the bridge, without the host and multicast entries.
neighbors() {
  arp -an -i "$(bridge_interface)" | awk '!/permanent/ && !/incomplete/ {gsub(/[()]/, "", $2); print $2}'
}

guest_ip() {
  if [ -n "$VM_HOST" ]; then echo "$VM_HOST"; return; fi
  local ip
  for ip in $(neighbors); do
    if nc -z -G 2 "$ip" 22 2>/dev/null; then echo "$ip"; return; fi
  done
  return 1
}

guest_ssh() {
  need VM_USER "WINVM_USER, the Windows user name"
  local ip
  ip="$(guest_ip)" || die "no guest with an open SSH port found. Run 'vm/winvm.sh bootstrap' first."
  ssh "${SSH_OPTS[@]}" "$VM_USER@$ip" "$@"
}

cmd_up() {
  need VM_NAME "WINVM_NAME, see 'utmctl list'"
  if utmctl status "$VM_NAME" | grep -q started; then
    echo "$VM_NAME is already started."
  else
    utmctl start "$VM_NAME"
    echo "Started $VM_NAME. Sign in to Windows in the UTM window."
  fi
}

cmd_down() {
  need VM_NAME "WINVM_NAME, see 'utmctl list'"
  utmctl stop "$VM_NAME"
}

cmd_bootstrap() {
  need VM_USER "WINVM_USER, the Windows user name"
  [ -f "$PUBLIC_KEY_FILE" ] || die "public key not found: $PUBLIC_KEY_FILE"
  local address serve_dir server_pid public_key
  address="$(bridge_address)"
  public_key="$(tr -d '\r\n' <"$PUBLIC_KEY_FILE")"
  case "$public_key" in *"'"*) die "the public key must not contain a single quote" ;; esac

  # The served copy contains the public key, so keep it out of the checkout.
  serve_dir="$(mktemp -d /tmp/winvm-bootstrap.XXXXXX)"
  PUBLIC_KEY="$public_key" VP_VERSION="$VP_VERSION" awk '
    { gsub(/__PUBLIC_KEY__/, ENVIRON["PUBLIC_KEY"]); gsub(/__VP_VERSION__/, ENVIRON["VP_VERSION"]); print }
  ' "$REPO_ROOT/vm/guest-bootstrap.ps1" >"$serve_dir/b.ps1"

  # Bind to the bridge address only: the file is reachable from guests, not from the LAN.
  (cd "$serve_dir" && exec python3 -m http.server "$SERVE_PORT" --bind "$address") >"$serve_dir/server.log" 2>&1 &
  server_pid=$!
  trap 'kill "$server_pid" 2>/dev/null || true; rm -rf "$serve_dir"' EXIT
  sleep 1
  kill -0 "$server_pid" 2>/dev/null || die "the HTTP server did not start: $(cat "$serve_dir/server.log")"

  cat <<MESSAGE
In the guest, open PowerShell with "Run as administrator" and type this line:

  irm http://$address:$SERVE_PORT/b.ps1 | iex

Waiting for SSH (the OpenSSH installation can take 2 to 10 minutes). Press Ctrl-C to stop.
MESSAGE

  local ip
  while :; do
    for ip in ${VM_HOST:-$(neighbors)}; do
      if ssh "${SSH_OPTS[@]}" "$VM_USER@$ip" "echo connected" >/dev/null 2>&1; then
        echo "SSH works: $VM_USER@$ip"
        return
      fi
    done
    sleep 5
  done
}

cmd_run() {
  need VM_USER "WINVM_USER, the Windows user name"
  local ip
  ip="$(guest_ip)" || die "no guest with an open SSH port found. Run 'vm/winvm.sh bootstrap' first."
  ssh "${SSH_OPTS[@]}" "$VM_USER@$ip" "if not exist $REMOTE_DIR mkdir $REMOTE_DIR"
  scp -q "${SSH_OPTS[@]}" \
    "$REPO_ROOT/package.json" "$REPO_ROOT/clean-cache.cjs" "$REPO_ROOT/reproduce.ps1" \
    "$VM_USER@$ip:$REMOTE_DIR/"
  ssh "${SSH_OPTS[@]}" "$VM_USER@$ip" \
    "powershell -NoProfile -ExecutionPolicy Bypass -File $REMOTE_DIR\\reproduce.ps1"
}

case "${1:-}" in
  up) cmd_up ;;
  down) cmd_down ;;
  bootstrap) cmd_bootstrap ;;
  ip) guest_ip || die "no guest with an open SSH port found" ;;
  ssh) shift; guest_ssh "$@" ;;
  run) cmd_run ;;
  -h | --help | help | "") usage ;;
  *) usage >&2; exit 1 ;;
esac
