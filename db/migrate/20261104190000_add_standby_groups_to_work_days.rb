# 自動配置画面で、待機の人をどの班の待機メンバーにするか手で決めた分({ "班" => [スタッフID, ...] })。
# 決めていない人は、時間割を作るときに今までどおり自動で班に振り分ける
class AddStandbyGroupsToWorkDays < ActiveRecord::Migration[8.1]
  def change
    add_column :work_days, :standby_groups, :json, default: {}, null: false
  end
end
