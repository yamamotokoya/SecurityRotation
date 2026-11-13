# 夜勤(日をまたぐ班)のコマ・例外配置が、始まった日の翌日の時刻かどうか(決まりは ShiftClock の先頭)。
# 時刻の列は「02:00」のままなので、翌日かどうかを作ったときに残しておく。
# あとから班の開始・終了時刻を変えても、作り直していない日のコマの読み方が変わらないようにするため。
# これまでのコマ・例外配置は日をまたぐものが作れなかったので、すべて false(当日)のまま
class AddNextDayToScheduleSlotsAndOverrides < ActiveRecord::Migration[8.1]
  def change
    add_column :schedule_slots, :next_day, :boolean, default: false, null: false
    add_column :schedule_overrides, :next_day, :boolean, default: false, null: false
  end
end
