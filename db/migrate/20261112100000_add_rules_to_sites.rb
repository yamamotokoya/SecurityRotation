# 現場の統一ルール。認識のずれからスタッフ同士が揉めないよう、責任者が文章で書き、
# スタッフは共有リンクから読む。いつ変わったかを見せるため、最後に変えた日時を別に持つ
# (現場の名前などを変えたときの updated_at とは分ける)。
# 1つ前の文章も残し、間違えて消したり書き換えたりしても戻せるようにする
class AddRulesToSites < ActiveRecord::Migration[8.1]
  def change
    add_column :sites, :rules_text, :text
    add_column :sites, :rules_updated_at, :datetime
    add_column :sites, :rules_previous_text, :text
  end
end
