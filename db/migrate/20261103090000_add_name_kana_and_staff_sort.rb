# スタッフ一覧の並べ替え。名前を「あいうえお順」にするためのふりがなと、
# 現場ごとに決める一覧の既定の並び順
class AddNameKanaAndStaffSort < ActiveRecord::Migration[8.1]
  def change
    add_column :staffs, :name_kana, :string
    add_column :sites, :staff_sort, :string, null: false, default: "name"
  end
end
