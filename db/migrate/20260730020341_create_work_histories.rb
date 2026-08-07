class CreateWorkHistories < ActiveRecord::Migration[8.1]
  def change
    create_table :work_histories do |t|
      t.references :staff, null: false, foreign_key: true
      t.date :work_date

      t.timestamps
    end
  end
end
