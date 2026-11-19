# 例外配置で人が抜けた元の配置場所を、ほかの人で埋めるか空けたままにするか(ScheduleOverride の先頭)。
# 空(nil)は今までどおり(これまでの例外配置はすべて空のまま)
class AddFillOriginalToScheduleOverrides < ActiveRecord::Migration[8.1]
  def change
    add_column :schedule_overrides, :fill_original, :boolean
  end
end
