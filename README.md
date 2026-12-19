# VaultSync

Automatisiertes Linux-Backup-Skript mit AES-256-GPG-Verschlüsselung, `rclone`/SFTP-Upload, automatischer Rotation und `systemd`-Timer.

## Installation (Debian/Ubuntu)
```bash
sudo mkdir -p /etc/vaultsync
sudo cp backup.sh /usr/local/bin/vaultsync.sh
sudo chmod +x /usr/local/bin/vaultsync.sh
sudo cp backup.conf.example /etc/vaultsync/backup.conf
sudo chmod 600 /etc/vaultsync/backup.conf

# Passphrase sicher anlegen
openssl rand -base64 32 | sudo tee /root/.vaultsync_passphrase >/dev/null
sudo chmod 600 /root/.vaultsync_passphrase

# systemd Timer aktivieren
sudo cp systemd/vaultsync.service systemd/vaultsync.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now vaultsync.timer
```

## Backup entschlüsseln & wiederherstellen
```bash
gpg --decrypt --output backup.tar.gz server_2026-12-19_03-00-00.tar.gz.gpg
tar -xzf backup.tar.gz -C /pfad/zum/restore
```
