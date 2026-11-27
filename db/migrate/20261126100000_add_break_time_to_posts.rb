# 交代なしの配置の「休憩の時間」(例: 12:00〜13:00)。勤務日の0時からの分で持つ(翌02:00 は 26 * 60。ShiftClock の先頭)。
# 両方とも空なら休憩の時間を決めない(今までどおり)。時間割はこの時間をその人の休憩にし、配置場所は空く(Post の先頭)。
# 例外配置(✎)で交代なしの配置の休憩を入れていた代わり(2026-11-26)
class AddBreakTimeToPosts < ActiveRecord::Migration[8.1]
  def up
    add_column :posts, :break_start_minute, :integer
    add_column :posts, :break_end_minute, :integer
  end

  def down
    remove_column :posts, :break_end_minute
    remove_column :posts, :break_start_minute
  end
end
