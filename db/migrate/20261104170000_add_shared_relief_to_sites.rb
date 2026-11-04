# 休憩回しを班をまたいで全部の持ち場で回すか(小さい現場向け)。初めは班の中だけで回す
class AddSharedReliefToSites < ActiveRecord::Migration[8.1]
  def change
    add_column :sites, :shared_relief, :boolean, default: false, null: false
  end
end
