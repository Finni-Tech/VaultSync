#!/usr/bin/env bash
set -euo pipefail
umask 077

CONFIG_FILE="${1:-/etc/vaultsync/backup.conf}"

if [[ ! -f "$CONFIG_FILE" ]]; then
  echo "Fehler: Config-Datei nicht gefunden: $CONFIG_FILE" >&2
  exit 1
fi

# shellcheck source=/dev/null
source "$CONFIG_FILE"

TIMESTAMP="$(date +%Y-%m-%d_%H-%M-%S)"
HOSTNAME_SHORT="$(hostname -s)"
ARCHIVE_NAME="${HOSTNAME_SHORT}_${TIMESTAMP}.tar.gz"
ENCRYPTED_FILE="${LOCAL_BACKUP_DIR}/${ARCHIVE_NAME}.gpg"
WORK_DIR="$(mktemp -d)"

notify_discord() {
  local title="$1"
  local message="$2"
  local color="$3"
  if [[ -n "${DISCORD_WEBHOOK_URL:-}" ]]; then
    curl -sS -X POST "$DISCORD_WEBHOOK_URL" \
      -H "Content-Type: application/json" \
      -d "{\"embeds\":[{\"title\":\"${title}\",\"description\":\"${message}\",\"color\":${color}}]}" >/dev/null || true
  fi
}

cleanup() {
  local exit_code=$?
  rm -rf "$WORK_DIR"
  if [[ $exit_code -ne 0 ]]; then
    echo "[ERROR] Backup fehlgeschlagen (Exit-Code: $exit_code)" >&2
    notify_discord "Backup fehlgeschlagen (${HOSTNAME_SHORT})" "Exit-Code ${exit_code} um ${TIMESTAMP}" 15548997
  fi
}
trap cleanup EXIT

mkdir -p "$LOCAL_BACKUP_DIR"

echo "[INFO] Starte Backup (${TIMESTAMP})..."

# 1. Optionaler Datenbank-Dump
TAR_EXTRA=()
if [[ -n "${MYSQL_DB:-}" ]]; then
  echo "[INFO] Erstelle MySQL-Dump für Datenbank: ${MYSQL_DB}"
  MYSQL_PWD="${MYSQL_PASS}" mysqldump -u "${MYSQL_USER}" --single-transaction --quick "$MYSQL_DB" \
    > "${WORK_DIR}/${MYSQL_DB}.sql"
  TAR_EXTRA=(-C "$WORK_DIR" "${MYSQL_DB}.sql")
fi

# 2. Archiv erstellen
echo "[INFO] Packe Verzeichnisse..."
# shellcheck disable=SC2086
tar -czf "${WORK_DIR}/${ARCHIVE_NAME}" ${BACKUP_DIRS} "${TAR_EXTRA[@]}"

# 3. Mit GPG (AES-256) verschlüsseln
if [[ ! -f "$GPG_PASSPHRASE_FILE" ]]; then
  echo "Fehler: Passphrase-Datei fehlt: $GPG_PASSPHRASE_FILE" >&2
  exit 1
fi

echo "[INFO] Verschlüssele Archiv..."
gpg --batch --yes --symmetric --cipher-algo AES256 \
  --passphrase-file "$GPG_PASSPHRASE_FILE" \
  --output "$ENCRYPTED_FILE" \
  "${WORK_DIR}/${ARCHIVE_NAME}"

# 4. Remote-Upload
case "${REMOTE_TYPE:-none}" in
  rclone)
    echo "[INFO] Lade Archiv via rclone hoch -> ${RCLONE_REMOTE}"
    rclone copy "$ENCRYPTED_FILE" "$RCLONE_REMOTE"
    echo "[INFO] Bereinige Remote-Backups älter als ${RETENTION_DAYS} Tage..."
    rclone delete "$RCLONE_REMOTE" --min-age "${RETENTION_DAYS}d"
    ;;
  sftp)
    echo "[INFO] Lade Archiv via SFTP hoch -> ${SFTP_TARGET}:${SFTP_DIR}"
    scp -q "$ENCRYPTED_FILE" "${SFTP_TARGET}:${SFTP_DIR}/"
    ssh "$SFTP_TARGET" "find '${SFTP_DIR}' -type f -name '${HOSTNAME_SHORT}_*.tar.gz.gpg' -mtime +${RETENTION_DAYS} -delete"
    ;;
  none)
    echo "[INFO] Kein Remote-Upload konfiguriert."
    ;;
  *)
    echo "Fehler: Unbekannter REMOTE_TYPE: ${REMOTE_TYPE}" >&2
    exit 1
    ;;
esac

# 5. Lokale Rotation
echo "[INFO] Lösche lokale Backups älter als ${RETENTION_DAYS} Tage..."
find "$LOCAL_BACKUP_DIR" -type f -name "${HOSTNAME_SHORT}_*.tar.gz.gpg" -mtime +"${RETENTION_DAYS}" -delete

FILE_SIZE="$(du -h "$ENCRYPTED_FILE" | cut -f1)"
echo "[OK] Backup abgeschlossen: ${ENCRYPTED_FILE} (${FILE_SIZE})"
notify_discord "Backup erfolgreich (${HOSTNAME_SHORT})" "Archiv: $(basename "$ENCRYPTED_FILE") (${FILE_SIZE})" 2278750
