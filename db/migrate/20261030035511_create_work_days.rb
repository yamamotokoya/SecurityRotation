# ★ 追加: 自動配置画面の割り当て結果(どのポストに誰を割り当てたか)を、
# これまでのセッションではなく日付ごとにDBへ保存する。別の端末から見ても
# 同じ内容になり、ログアウトしても消えず、前日に翌日分を準備できる。
class CreateWorkDays < ActiveRecord::Migration[8.1]
  def change
    create_table :work_days do |t|
      t.date :date, null: false
      t.json :assignments, null: false, default: {}
      t.json :unassigned_staff_ids, null: false, default: []
      t.string :policy

      t.timestamps
    end
    add_index :work_days, :date, unique: true
  end
end
