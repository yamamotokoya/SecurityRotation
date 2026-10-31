#!/bin/sh
# サーバーのバックアップを手元の Mac にコピーする(サーバーが壊れたときの保険)。
#   script/server/pull-backups.sh
# 既にコピー済みのファイルは取り直さない。保存先は ~/Backups/security_rotation
set -eu

HOST=${BACKUP_HOST:-ubuntu@133.18.160.152}
KEY=${BACKUP_SSH_KEY:-$HOME/.ssh/kagoya_vps.key}
LOCAL=${BACKUP_LOCAL_DIR:-$HOME/Backups/security_rotation}

mkdir -p "$LOCAL"
chmod 700 "$LOCAL"

# バックアップのフォルダは root 専用なので、sudo で読み出して tar で受け取る
ssh -i "$KEY" "$HOST" "sudo sh -c 'cd /var/backups/security_rotation && tar cf - production-*.sqlite3.gz'" \
  | tar xkf - -C "$LOCAL"

ls -lh "$LOCAL" | tail -5
echo "保存先: $LOCAL"
