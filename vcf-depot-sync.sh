#!/usr/bin/env bash
# Sync a VCF offline depot with the VCF Download Tool.
#   vcf-depot-sync --list   show what would match, download nothing
#   vcf-depot-sync          download
set -uo pipefail
umask 022

CONF=${VCF_DEPOT_CONF:-/etc/vcf-depot-sync.conf}
MODE=download
case "${1:-}" in
  "") ;;
  --list) MODE=list ;;
  *) echo "Usage: $0 [--list]" >&2; exit 2 ;;
esac

log() { echo "[$(date '+%F %T')] $*"; }
die() { log "ERROR: $*" >&2; exit 1; }

[[ -r $CONF ]] || die "cannot read $CONF"
# shellcheck source=/dev/null
source "$CONF" || die "cannot load $CONF"

for v in VDT DEPOT_STORE ACTIVATION_CODE_FILE SKU MIN_FREE_GB ATTEMPTS RETRY_DELAY; do
  [[ -n ${!v:-} ]] || die "$v is not set in $CONF"
done
[[ ${#JOBS[@]} -gt 0 ]] || die "JOBS is empty in $CONF"
[[ -x $VDT ]] || die "download tool not found: $VDT"
[[ -s $ACTIVATION_CODE_FILE ]] || die "activation code missing or empty: $ACTIVATION_CODE_FILE"
[[ -d $DEPOT_STORE ]] || die "depot store not found: $DEPOT_STORE (not mounted?)"

# Never let two syncs write to the depot at once
exec 9>"${LOCK_FILE:-/run/lock/vcf-depot-sync.lock}" || die "cannot open lock file"
flock -n 9 || die "another sync is already running"

if [[ $MODE == download ]]; then
  free=$(df --output=avail -BG "$DEPOT_STORE" | tail -1 | tr -dc 0-9)
  (( free >= MIN_FREE_GB )) || die "only ${free} GB free on $DEPOT_STORE, need $MIN_FREE_GB"
fi

run_job() {
  local version type extra attempt rc=1
  read -r version type extra <<<"$1"
  local args=(binaries "$MODE" --sku "$SKU" --vcf-version "$version" --type "$type"
              --depot-download-activation-code-file "$ACTIVATION_CODE_FILE")
  [[ $MODE == download ]] && args+=(--depot-store "$DEPOT_STORE")
  [[ -n ${PROXY_SERVER:-} ]] && args+=(--proxy-server "$PROXY_SERVER")
  # shellcheck disable=SC2206  # extra flags are meant to be split
  [[ -n $extra ]] && args+=($extra)

  for (( attempt=1; attempt<=ATTEMPTS; attempt++ )); do
    log "START $MODE $version $type $extra (attempt $attempt/$ATTEMPTS)"
    # No stdin: an unexpected prompt fails instead of hanging the service
    "$VDT" "${args[@]}" </dev/null 9>&-
    rc=$?
    (( rc == 0 )) && { log "OK    $version $type $extra"; return 0; }
    log "WARN  exit code $rc"
    (( attempt < ATTEMPTS )) && sleep "$RETRY_DELAY"
  done
  return "$rc"
}

failed=0
for job in "${JOBS[@]}"; do
  run_job "$job" || { log "ERROR: job failed: $job"; failed=$((failed + 1)); }
done

if [[ $MODE == download ]]; then
  # Restore SELinux labels so the web server can read new files
  if command -v selinuxenabled >/dev/null && selinuxenabled; then
    restorecon -R "$DEPOT_STORE" || log "WARN  restorecon failed"
  fi
  log "Depot size: $(du -sh "$DEPOT_STORE" | cut -f1)"
fi

(( failed == 0 )) || die "$failed of ${#JOBS[@]} job(s) failed"
log "All ${#JOBS[@]} job(s) finished"
