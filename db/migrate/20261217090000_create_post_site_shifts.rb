# 配置場所の「必要な勤務」(勤務を分けた現場だけ。Post の先頭の「必要な勤務」。作り手の決め 2026-12-17)。
# 行の無い配置場所は全部の勤務で使う(今までと同じ)。今ある行には何も書かない
class CreatePostSiteShifts < ActiveRecord::Migration[8.1]
  def change
    create_table :post_site_shifts do |t|
      t.references :post, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :site_shift, null: false, foreign_key: { on_delete: :cascade }, index: true
      t.timestamps
    end
    add_index :post_site_shifts, [ :post_id, :site_shift_id ], unique: true
  end
end
