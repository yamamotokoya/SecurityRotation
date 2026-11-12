#!/bin/sh
# 本番サーバーに、データベースの毎日のバックアップを設置する(手元の Mac から実行)。
#   script/server/install-backup.sh
#
# - サーバーに sqlite3 と rsync(写真のファイルの写し)を入れる
# - backup-db.sh を /usr/local/bin に置き、毎日 3:30(サーバー時刻=日本時間)に実行する
# - 設置後に1回実行して、バックアップが取れることを確かめる
# 何度実行しても同じ状態になる。
set -eu

HOST=${BACKUP_HOST:-ubuntu@133.18.160.152}
KEY=${BACKUP_SSH_KEY:-$HOME/.ssh/kagoya_vps.key}
DIR=$(cd "$(dirname "$0")" && pwd)

scp -i "$KEY" -q "$DIR/backup-db.sh" "$HOST:/tmp/security_rotation_backup_db.sh"

ssh -i "$KEY" "$HOST" 'set -eu
command -v sqlite3 >/dev/null || { sudo apt-get update -qq && sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq sqlite3 >/dev/null; }
command -v rsync >/dev/null || { sudo apt-get update -qq && sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq rsync >/dev/null; }
sudo install -m 755 /tmp/security_rotation_backup_db.sh /usr/local/bin/security_rotation_backup_db
rm /tmp/security_rotation_backup_db.sh
echo "30 3 * * * root /usr/local/bin/security_rotation_backup_db >> /var/log/security_rotation_backup.log 2>&1" \
  | sudo tee /etc/cron.d/security_rotation_backup >/dev/null
sudo chmod 644 /etc/cron.d/security_rotation_backup
sudo /usr/local/bin/security_rotation_backup_db
sudo ls -lh /var/backups/security_rotation'
