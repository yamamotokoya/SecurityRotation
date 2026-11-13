# サービスの運営者(持ち主)の印。数字の画面(FunnelsController)を見られるのはこの印のある人だけ。
# 付け外しは rake の users:operator・users:operator_off で行う(画面からは変えられない)
class AddOperatorToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :operator, :boolean, null: false, default: false
  end
end
