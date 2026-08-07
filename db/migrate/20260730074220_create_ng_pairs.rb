class CreateNgPairs < ActiveRecord::Migration[8.1]
  def change
    create_table :ng_pairs do |t|
      t.references :staff, null: false, foreign_key: true
      t.references :ng_staff, null: false, foreign_key: { to_table: :staffs }
      t.timestamps
    end
  end
end
