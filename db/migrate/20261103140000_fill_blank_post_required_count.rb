# 必要人数が空のまま保存された配置場所があり、自動配置が 500 エラーで止まっていた。
# 空のものは、時間割づくり(RotationGroupsController)がすでにそう扱っているとおり1名にする
class FillBlankPostRequiredCount < ActiveRecord::Migration[8.1]
  def up
    execute "UPDATE posts SET required_count = 1 WHERE required_count IS NULL"
  end

  def down; end
end
