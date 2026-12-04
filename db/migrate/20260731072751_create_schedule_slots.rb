class CreateScheduleSlots < ActiveRecord::Migration[7.0]
  def change
    create_table :schedule_slots do |t|
      t.references :rotation_group, null: false, foreign_key: true
      t.references :staff, null: false, foreign_key: true
      # ★ post_id は休憩の時に nil にできるよう null: false はつけない
      t.references :post, foreign_key: true
      t.integer    :slot_type, null: false, default: 0 # 0: duty, 1: rest, 2: standby
      t.time       :start_time, null: false
      t.time       :end_time, null: false

      t.timestamps
    end
  end
end
