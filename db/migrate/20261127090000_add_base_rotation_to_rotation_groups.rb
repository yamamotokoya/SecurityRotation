# 基本のローテーション(ROADMAP 2-14 の1。PostActivation の先頭)。
# - rotation_groups.base_rotation: 基本のローテーションの印。その日の「必要」をまだ決めていない日は、
#   このローテーションに入っている配置場所(基本の配置場所でなくても)を「必要」として扱う。
#   今あるローテーションには付けない(今の使い方を勝手に変えない)。
#   配置場所を回るローテーション(multi_post)だけに使う。交代ありの配置の専用のもの(single_post)は、
#   配置場所の base_post で足りるので付けない
# 今日より前の日は、基本の配置場所のマイグレーション(20261121090000)で決めた日になっているので、
# ここでは日の印に触らない
class AddBaseRotationToRotationGroups < ActiveRecord::Migration[8.1]
  def up
    add_column :rotation_groups, :base_rotation, :boolean, default: false, null: false
  end

  def down
    remove_column :rotation_groups, :base_rotation
  end
end
