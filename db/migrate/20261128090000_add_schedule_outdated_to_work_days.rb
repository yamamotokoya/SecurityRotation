# 時間割を作ったあとに配置の画面で名札を動かした(=時間割が前の配置のまま)かの印(WorkDay の先頭)
class AddScheduleOutdatedToWorkDays < ActiveRecord::Migration[8.1]
  def change
    add_column :work_days, :schedule_outdated, :boolean, default: false, null: false
  end
end
