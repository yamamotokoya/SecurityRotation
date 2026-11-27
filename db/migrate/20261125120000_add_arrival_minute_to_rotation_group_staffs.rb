# 当日の朝に足した人の来る時刻(ROADMAP 2-14 の3・案A)。その日のローテーションのメンバー(work_date ごとの行)に持つので、
# 翌日には持ち越さない。勤務日の0時からの分(夜勤の翌2:00 は 26 * 60)。null は最初のコマから
class AddArrivalMinuteToRotationGroupStaffs < ActiveRecord::Migration[8.1]
  def up
    add_column :rotation_group_staffs, :arrival_minute, :integer
  end

  def down
    remove_column :rotation_group_staffs, :arrival_minute
  end
end
