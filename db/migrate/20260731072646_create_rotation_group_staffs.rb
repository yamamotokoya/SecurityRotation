class CreateRotationGroupStaffs < ActiveRecord::Migration[7.0]
  def change
    create_table :rotation_group_staffs do |t|
      t.references :rotation_group, null: false, foreign_key: true
      t.references :staff, null: false, foreign_key: true

      t.timestamps
    end
    # 同じグループに同じスタッフが重複登録されないように保護
    add_index :rotation_group_staffs, [ :rotation_group_id, :staff_id ], unique: true
  end
end
