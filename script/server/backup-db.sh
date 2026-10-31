#!/bin/sh
# 本番データベース(SQLite)のバックアップ。VPS 上で毎日 cron から実行する。
# (script/server/install-backup.sh がサーバーに設置する)
#
# - sqlite3 の .backup で、アプリを止めずに整合性の取れたコピーを取る
# - コピーが壊れていないか integrity_check で確かめてから圧縮する
# - 保存期間(KEEP_DAYS)を過ぎたものは消す
#
# キャッシュ・ジョブ・ActionCable 用の DB(production_cache などは)は
# 消えても作り直されるので、業務データの production.sqlite3 だけを対象にする。
set -eu

SRC=/var/lib/docker/volumes/security_rotation_storage/_data/production.sqlite3
DEST=/var/backups/security_rotation
KEEP_DAYS=30

mkdir -p "$DEST"
chmod 700 "$DEST"

stamp=$(date +%Y%m%d-%H%M)
file="$DEST/production-$stamp.sqlite3"

sqlite3 "$SRC" ".backup '$file'"
result=$(sqlite3 "$file" "PRAGMA integrity_check;")
if [ "$result" != "ok" ]; then
  echo "バックアップの検査に失敗しました: $result" >&2
  rm -f "$file"
  exit 1
fi

gzip "$file"
chmod 600 "$file.gz"
find "$DEST" -name 'production-*.sqlite3.gz' -mtime +"$KEEP_DAYS" -delete

echo "バックアップ完了: $file.gz"
