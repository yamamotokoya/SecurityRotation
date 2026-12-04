class CreateRotationGroups < ActiveRecord::Migration[7.0]
  def change
    create_table :rotation_groups do |t|
      t.string  :name, null: false                            # グループ名
      t.integer :rotation_type, null: false, default: 0       # 0: single_post, 1: multi_post, 2: fixed
      t.integer :slot_duration_minutes, null: false, default: 30 # 1コマの分数
      t.time    :start_time, null: false, default: "08:00"    # 開始時刻
      t.time    :end_time, null: false, default: "17:00"      # 終了時刻

      t.timestamps
    end
  end
end
