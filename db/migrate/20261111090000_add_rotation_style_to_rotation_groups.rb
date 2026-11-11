# 班の回り方(RotationGroup の先頭)。0 = 複数の配置場所を回る(今までの動き)、1 = 配置場所は固定。
# 今ある班は全部 0 のままにして、今の現場の動きは変えない
class AddRotationStyleToRotationGroups < ActiveRecord::Migration[8.1]
  def change
    add_column :rotation_groups, :rotation_style, :integer, null: false, default: 0
  end
end
