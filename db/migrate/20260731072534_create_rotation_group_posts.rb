class CreateRotationGroupPosts < ActiveRecord::Migration[7.0]
  def change
    create_table :rotation_group_posts do |t|
      t.references :rotation_group, null: false, foreign_key: true
      t.references :post, null: false, foreign_key: true

      t.timestamps
    end
    # 同じグループに同じポストが重複登録されないように保護
    add_index :rotation_group_posts, [ :rotation_group_id, :post_id ], unique: true
  end
end
