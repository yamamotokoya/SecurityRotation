# 配置場所ごとの「候補グループ」は使われていなかったので無くす。
# 循環グループは循環グループの画面で、単独交代の配置場所を選んで組み合わせる
class DropPostRotationOptions < ActiveRecord::Migration[8.1]
  def change
    drop_table :post_rotation_options do |t|
      t.references :post, null: false, foreign_key: true, index: true
      t.string :rotation_type, null: false
      t.string :group_code
      t.timestamps
      t.index [ :post_id, :rotation_type, :group_code ], unique: true, name: "index_post_rotation_options_on_post_and_type_and_code"
    end
  end
end
