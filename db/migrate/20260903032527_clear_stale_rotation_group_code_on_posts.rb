class ClearStaleRotationGroupCodeOnPosts < ActiveRecord::Migration[8.1]
  def up
    # 循環グループ(multi_post)以外に変更されたのに、古い rotation_group_code が
    # 残ったままのポストを一括で修正する(モデル側にも今後発生しないよう
    # before_validationを追加済み)
    execute <<~SQL
      UPDATE posts
      SET rotation_group_code = NULL
      WHERE (rotation_type IS NULL OR rotation_type != 'multi_post')
        AND rotation_group_code IS NOT NULL
    SQL
  end

  def down
    # 元の値は分からないため復元不可
  end
end
