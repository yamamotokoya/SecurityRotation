# ★ 追加: 時間割(コマ)・例外配置・グループのメンバーを日付ごとに持てるようにする。
# これまでは常に「今日1日分」しか保存できず、翌日分を作ると今日の時間割が
# 上書きされて消えていた。既存の行はこのマイグレーションを実行した日の
# データとして扱う。
class AddWorkDateToScheduleData < ActiveRecord::Migration[8.1]
  TABLES = %i[schedule_slots schedule_overrides rotation_group_staffs].freeze

  def up
    TABLES.each do |table|
      add_column table, :work_date, :date
      execute "UPDATE #{table} SET work_date = #{connection.quote(Date.current)}"
      change_column_null table, :work_date, false
    end

    add_index :schedule_slots, [ :rotation_group_id, :work_date ]

    remove_index :schedule_overrides, name: "index_schedule_overrides_on_group_staff_time"
    add_index :schedule_overrides, [ :rotation_group_id, :staff_id, :work_date, :start_time ],
      unique: true, name: "index_schedule_overrides_on_group_staff_date_time"

    remove_index :rotation_group_staffs, name: "index_rotation_group_staffs_on_rotation_group_id_and_staff_id"
    add_index :rotation_group_staffs, [ :rotation_group_id, :staff_id, :work_date ],
      unique: true, name: "index_rotation_group_staffs_on_group_staff_date"
  end

  def down
    remove_index :rotation_group_staffs, name: "index_rotation_group_staffs_on_group_staff_date"
    remove_index :schedule_overrides, name: "index_schedule_overrides_on_group_staff_date_time"
    remove_index :schedule_slots, [ :rotation_group_id, :work_date ]

    # 日付をまたいだ重複は、元の一意インデックスを張れないので最新日付だけ残す
    execute <<~SQL
      DELETE FROM rotation_group_staffs WHERE id NOT IN (
        SELECT MAX(id) FROM rotation_group_staffs GROUP BY rotation_group_id, staff_id
      )
    SQL
    execute <<~SQL
      DELETE FROM schedule_overrides WHERE id NOT IN (
        SELECT MAX(id) FROM schedule_overrides GROUP BY rotation_group_id, staff_id, start_time
      )
    SQL

    add_index :rotation_group_staffs, [ :rotation_group_id, :staff_id ], unique: true
    add_index :schedule_overrides, [ :rotation_group_id, :staff_id, :start_time ],
      unique: true, name: "index_schedule_overrides_on_group_staff_time"

    TABLES.each { |table| remove_column table, :work_date }
  end
end
