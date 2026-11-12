#!/bin/sh
# サーバーのバックアップを手元の Mac にコピーする(サーバーが壊れたときの保険)。
#   script/server/pull-backups.sh
# 既にコピー済みのファイルは取り直さない。保存先は ~/Backups/security_rotation
# データベースは全部の日の分、写真のファイルは一番新しい日の分(files-日時)だけを取る
set -eu

HOST=${BACKUP_HOST:-ubuntu@133.18.160.152}
KEY=${BACKUP_SSH_KEY:-$HOME/.ssh/kagoya_vps.key}
LOCAL=${BACKUP_LOCAL_DIR:-$HOME/Backups/security_rotation}

mkdir -p "$LOCAL"
chmod 700 "$LOCAL"

# バックアップのフォルダは root 専用なので、sudo で読み出して tar で受け取る
ssh -i "$KEY" "$HOST" "sudo sh -c 'cd /var/backups/security_rotation && tar cf - production-*.sqlite3.gz'" \
  | tar xkf - -C "$LOCAL"

# 写真のファイル: サーバーの一番新しい files-日時 のフォルダ(まだ手元に無いときだけ)
latest=$(ssh -i "$KEY" "$HOST" "sudo sh -c 'ls -1d /var/backups/security_rotation/files-* 2>/dev/null | sort | tail -n 1'" || true)
if [ -n "$latest" ] && [ ! -d "$LOCAL/$(basename "$latest")" ]; then
  ssh -i "$KEY" "$HOST" "sudo tar cf - -C /var/backups/security_rotation $(basename "$latest")" | tar xf - -C "$LOCAL"
fi

ls -lh "$LOCAL" | tail -5
echo "保存先: $LOCAL"
