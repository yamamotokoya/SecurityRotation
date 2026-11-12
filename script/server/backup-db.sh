#!/bin/sh
# 本番データベース(SQLite)と、トラブル報告の写真のファイルのバックアップ。VPS 上で毎日 cron から実行する。
# (script/server/install-backup.sh がサーバーに設置する)
#
# ■ データベース
# - sqlite3 の .backup で、アプリを止めずに整合性の取れたコピーを取る
# - コピーが壊れていないか integrity_check で確かめてから圧縮する
# キャッシュ・ジョブ・ActionCable 用の DB(production_cache などは)は
# 消えても作り直されるので、業務データの production.sqlite3 だけを対象にする。
#
# ■ 写真のファイル(Active Storage の保存先。ボリュームの中の、データベース以外のファイル)
# - データベースのコピーを取ったあとに、写真のファイルを日付ごとのフォルダに写す。
#   この順なら、コピーしたデータベースが指す写真は(その数秒の間に削除されたものを除いて)そろう
# - 写真のファイルは一度保存したら書き換わらないので、前の日のフォルダと同じファイルは
#   ハードリンクにする(rsync --link-dest)。毎日まるごと写しても、ディスクは増えた分しか使わない
#
# - 保存期間(KEEP_DAYS)を過ぎたものは消す
set -eu

VOLUME=/var/lib/docker/volumes/security_rotation_storage/_data
SRC="$VOLUME/production.sqlite3"
DEST=/var/backups/security_rotation
KEEP_DAYS=30

mkdir -p "$DEST"
chmod 700 "$DEST"

stamp=$(date +%Y%m%d-%H%M)
file="$DEST/production-$stamp.sqlite3"

# --- データベース ---
sqlite3 "$SRC" ".backup '$file'"
result=$(sqlite3 "$file" "PRAGMA integrity_check;")
if [ "$result" != "ok" ]; then
  echo "バックアップの検査に失敗しました: $result" >&2
  rm -f "$file"
  exit 1
fi

gzip "$file"
chmod 600 "$file.gz"

# --- 写真のファイル ---
files_dir="$DEST/files-$stamp"
latest=$(ls -1d "$DEST"/files-* 2>/dev/null | sort | tail -n 1 || true)
link_dest=""
if [ -n "$latest" ]; then
  link_dest="--link-dest=$latest"
fi
# データベース(*.sqlite3 とその作業用ファイル)は上で取っているので除く
# shellcheck disable=SC2086
rsync -a --delete $link_dest \
  --exclude='*.sqlite3' --exclude='*.sqlite3-*' --exclude='.keep' \
  "$VOLUME/" "$files_dir/"
chmod 700 "$files_dir"
# rsync -a はフォルダの日時を元のボリュームの日時にするので、古いものの削除で消されないよう今の日時にする
touch "$files_dir"

find "$DEST" -maxdepth 1 -name 'production-*.sqlite3.gz' -mtime +"$KEEP_DAYS" -delete
find "$DEST" -maxdepth 1 -type d -name 'files-*' -mtime +"$KEEP_DAYS" -exec rm -rf {} +

echo "バックアップ完了: $file.gz と $files_dir"
