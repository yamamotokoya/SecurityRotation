# 循環グループに入っている配置場所を、日によって単独交代で使うための印。
# 初期値は「グループで回す」なので、今までの時間割の作られ方は変わらない
class AddSoloToPostActivations < ActiveRecord::Migration[8.1]
  def change
    add_column :post_activations, :solo, :boolean, default: false, null: false
    add_column :day_template_posts, :solo, :boolean, default: false, null: false
  end
end
