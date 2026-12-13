# 勤務を分ける(SiteShift の先頭。設計 notes/design-split-shifts-2026-12-11.md)。
# 今の行には何も書かない(勤務が空 = 分けていない現場のまま。今までと同じに動く)
class CreateSiteShifts < ActiveRecord::Migration[8.1]
  def change
    create_table :site_shifts do |t|
      t.references :site, null: false, foreign_key: true
      t.string :name, null: false
      t.boolean :auto_name, null: false, default: true
      t.time :start_time, null: false
      t.time :end_time, null: false
      t.integer :position, null: false, default: 0
      t.timestamps
    end

    # 出勤は勤務ごとに1行(勤務を消したら勤務を空にして残す)
    add_reference :work_histories, :site_shift, foreign_key: { on_delete: :nullify }, index: true
    # 同じ人・同じ日・同じ勤務の出勤は1行(二度押しで2行にしない。Staff#attend_on! が重なりを吸収する)
    add_index :work_histories, [ :site_id, :staff_id, :work_date, :site_shift_id ], unique: true,
              where: "site_shift_id IS NOT NULL", name: "index_work_histories_on_shift_day"
    # 勤務の無い出勤も、今までどおり1人1日1行(出勤の切り替えは、行があれば外す・無ければ作るの作りで、もともと1行)。
    # 名簿から消した人の行(staff_id が空)は数えない。本番に重なる行が無いことは、出す前に本番のコピーで確かめる
    add_index :work_histories, [ :site_id, :staff_id, :work_date ], unique: true,
              where: "site_shift_id IS NULL AND staff_id IS NOT NULL", name: "index_work_histories_on_day_without_shift"
    # 勤務ごとのローテーションの写し(RotationGroup.for_post!)。勤務を消すときは写しを先に消す
    add_reference :rotation_groups, :site_shift, foreign_key: true, index: true
    # 名札の配置は勤務ごとの行。共有リンク・必要を決めた印・休憩回しの記録は日の行(勤務が空)
    add_reference :work_days, :site_shift, foreign_key: true, index: false

    remove_index :work_days, [ :site_id, :date ], name: "index_work_days_on_site_id_and_date", unique: true
    add_index :work_days, [ :site_id, :date ], unique: true, where: "site_shift_id IS NULL",
              name: "index_work_days_on_site_id_and_date_day_row"
    add_index :work_days, [ :site_id, :date, :site_shift_id ], unique: true, where: "site_shift_id IS NOT NULL",
              name: "index_work_days_on_site_id_and_date_and_shift"

    # 戻すときは、ここ(戻す順では索引を戻す前)で勤務の行を先に消す
    # (残したままだと、同じ日の行が2つ以上になって一意の索引を戻せない)
    reversible do |dir|
      dir.down { execute "DELETE FROM work_days WHERE site_shift_id IS NOT NULL" }
    end
  end
end
