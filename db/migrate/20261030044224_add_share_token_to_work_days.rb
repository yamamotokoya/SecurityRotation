# ★ 追加: 隊員向けの閲覧専用リンク(/s/:token)用のトークン。
# 管理者が「共有リンクを発行」したときにだけ作られる。
class AddShareTokenToWorkDays < ActiveRecord::Migration[8.1]
  def change
    add_column :work_days, :share_token, :string
    add_index :work_days, :share_token, unique: true
  end
end
