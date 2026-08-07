class CreateStaffs < ActiveRecord::Migration[8.1]
  def change
    create_table :staffs do |t|
      t.string :employee_number
      t.string :name
      t.string :staff_type
      t.string :branch_name
      t.integer :score_adjustment
      t.text :notes

      t.timestamps
    end
  end
end
