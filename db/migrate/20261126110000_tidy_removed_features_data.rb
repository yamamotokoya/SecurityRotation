# 機能整理(2026-11-26)の後片付け。データの値だけを直す(列は消さない)。
# - 前に例外専用だった配置場所(posts.exception_only = true)は、時間割に入れない古い配置場所として扱う。
#   前の画面では「基本の配置場所」と「例外専用」の両方にチェックを付けられたので、基本の印を外し、
#   今日(日本時間)以降の「必要」(post_activations)も消す。毎日の配置にいきなり入らないように
# - 回り方の「配置場所は固定」(rotation_style = 1 = stay)は計算から外したので、残っていれば rotate(0)にそろえる
#   (2026-11-21 のマイグレーションのあとに見本で作ったものなど)
# 戻しても、どれを直したかは残していないので、down では何もしない
class TidyRemovedFeaturesData < ActiveRecord::Migration[8.1]
  def up
    today = Time.find_zone("Asia/Tokyo").today
    execute "UPDATE posts SET base_post = 0 WHERE exception_only = 1 AND base_post = 1"
    execute <<~SQL
      DELETE FROM post_activations
      WHERE active_date >= #{connection.quote(today)}
        AND post_id IN (SELECT id FROM posts WHERE exception_only = 1)
    SQL
    execute "UPDATE rotation_groups SET rotation_style = 0 WHERE rotation_style = 1"
  end

  def down
    # どれを直したかは残していないので、戻さない
  end
end
