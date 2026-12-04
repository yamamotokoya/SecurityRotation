class CreateRotationGroupTimeRules < ActiveRecord::Migration[7.0]
  def change
    create_table :rotation_group_time_rules do |t|
      t.references :rotation_group, null: false, foreign_key: true
      t.time       :start_time, null: false             # 例: 12:00
      t.time       :end_time, null: false               # 例: 14:00
      t.integer    :slot_duration_minutes, null: false # 例: 60

      t.timestamps
    end
  end
end
