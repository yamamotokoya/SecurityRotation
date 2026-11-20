# 配置場所の負担度(1〜3、0.5刻み。Post の先頭)。任意の設定で、空(nil)は「1(普通)」として数える
class AddBurdenToPosts < ActiveRecord::Migration[8.1]
  def change
    add_column :posts, :burden, :decimal, precision: 2, scale: 1
  end
end
