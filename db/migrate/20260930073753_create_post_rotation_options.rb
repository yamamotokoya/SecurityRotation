class CreatePostRotationOptions < ActiveRecord::Migration[8.1]
  def up
    create_table :post_rotation_options do |t|
      t.references :post, null: false, foreign_key: true
      t.string :rotation_type, null: false
      t.string :group_code

      t.timestamps
    end
    add_index :post_rotation_options, [ :post_id, :rotation_type, :group_code ], unique: true, name: "index_post_rotation_options_on_post_and_type_and_code"

    # 既存の配置場所は、現在設定されているローテーションをそのまま
    # 「候補グループ」の1件目として登録しておく(候補が空のまま始まらないように)
    execute <<~SQL
      INSERT INTO post_rotation_options (post_id, rotation_type, group_code, created_at, updated_at)
      SELECT id, rotation_type, rotation_group_code, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP FROM posts
      WHERE rotation_type IS NOT NULL
    SQL
  end

  def down
    drop_table :post_rotation_options
  end
end
