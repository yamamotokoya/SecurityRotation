# 休憩回しを班をまたいで共有した日の、共有した班・各班の持ち場の人・休憩回しの人。
# 1つの班だけ作り直すときも、共有した班ごと作り直すために使う
class AddSharedReliefToWorkDays < ActiveRecord::Migration[8.1]
  def change
    add_column :work_days, :shared_relief, :json, default: {}, null: false
  end
end
