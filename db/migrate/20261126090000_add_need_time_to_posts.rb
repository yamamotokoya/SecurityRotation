# 配置場所の「必要な時間」(例: 11:00〜14:00)。勤務日の0時からの分で持つ(翌02:00 は 26 * 60。ShiftClock の先頭)。
# 両方とも空なら一日中。時間割はこの時間だけ、その配置場所に人を回す(Post の先頭)。
# 例外配置(✎)と例外専用の配置場所の代わり。schedule_overrides と posts.exception_only の列は残す
class AddNeedTimeToPosts < ActiveRecord::Migration[8.1]
  def up
    add_column :posts, :need_start_minute, :integer
    add_column :posts, :need_end_minute, :integer
  end

  def down
    remove_column :posts, :need_end_minute
    remove_column :posts, :need_start_minute
  end
end
