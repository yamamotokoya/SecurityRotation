# 時間割の記録(あとからクレームが来たときに「その日その時間その場所に誰がいたか」を調べる)。
# - schedule_record_days: 現場・日付ごとに「書き写し済み」の印。同じ日を二度書き写さないための一意の索引
# - schedule_records: 書き写したコマ。スタッフ名・配置場所名などを文字で持つので、
#   元のスタッフ・配置場所・班を消しても残る(外部キーは現場と書き写しの印だけ)。
#   まだ書き写していない日のコマを、配置場所・班・スタッフを消す前に先に残した分(先取り)は
#   early を立て、書き写しの印(schedule_record_day_id)はその日を書き写すときに付ける
# - schedule_change_logs: 時間割に手動で入れた変更(誰が・いつ・何を・どう変えた)
# - day_notes: 責任者がその日に書く一言メモ
class CreateScheduleRecords < ActiveRecord::Migration[8.1]
  def change
    create_table :schedule_record_days do |t|
      t.references :site, null: false, foreign_key: true, index: false
      t.date :work_date, null: false
      t.datetime :recorded_at, null: false
      t.integer :records_count, default: 0, null: false
      t.timestamps
    end
    add_index :schedule_record_days, %i[site_id work_date], unique: true

    create_table :schedule_records do |t|
      t.references :schedule_record_day, foreign_key: true
      t.boolean :early, default: false, null: false
      t.references :site, null: false, foreign_key: true, index: false
      t.date :work_date, null: false
      t.string :slot_type, null: false
      t.string :start_time, null: false
      t.string :end_time, null: false
      t.string :staff_name
      t.string :employee_number
      t.string :post_name
      t.string :group_name
      t.timestamps
    end
    add_index :schedule_records, %i[site_id work_date]

    create_table :schedule_change_logs do |t|
      t.references :site, null: false, foreign_key: true, index: false
      t.date :work_date, null: false
      t.integer :user_id
      t.string :user_email
      t.string :summary, null: false
      t.json :details, default: [], null: false
      t.integer :details_omitted, default: 0, null: false
      t.timestamps
    end
    add_index :schedule_change_logs, %i[site_id work_date]

    create_table :day_notes do |t|
      t.references :site, null: false, foreign_key: true, index: false
      t.date :work_date, null: false
      t.text :body, null: false
      t.integer :user_id
      t.string :user_email
      t.timestamps
    end
    add_index :day_notes, %i[site_id work_date]
  end
end
