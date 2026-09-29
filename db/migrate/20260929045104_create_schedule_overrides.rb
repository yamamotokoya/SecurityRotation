class CreateScheduleOverrides < ActiveRecord::Migration[8.1]
  def change
    create_table :schedule_overrides do |t|
      t.references :rotation_group, null: false, foreign_key: true
      t.references :staff, null: false, foreign_key: true
      t.references :post, null: false, foreign_key: true
      t.time :start_time, null: false

      t.timestamps
    end

    # 同じスタッフ・同じ時間帯に複数の例外配置が重複登録されないように保護
    add_index :schedule_overrides, [ :rotation_group_id, :staff_id, :start_time ], unique: true, name: "index_schedule_overrides_on_group_staff_time"
  end
end
