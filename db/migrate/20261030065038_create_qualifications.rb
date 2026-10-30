class CreateQualifications < ActiveRecord::Migration[8.1]
  def change
    # 資格(警備なら「施設警備2級」などの検定)。スタッフが持つ資格と、
    # ポストごとに必要な有資格者の人数を表す
    create_table :qualifications do |t|
      t.string :name, null: false
      t.timestamps
    end
    add_index :qualifications, :name, unique: true

    create_table :staff_qualifications do |t|
      t.references :staff, null: false, foreign_key: true
      t.references :qualification, null: false, foreign_key: true
      t.timestamps
    end
    add_index :staff_qualifications, [ :staff_id, :qualification_id ], unique: true

    create_table :post_qualification_requirements do |t|
      t.references :post, null: false, foreign_key: true
      t.references :qualification, null: false, foreign_key: true
      t.integer :required_count, null: false, default: 1
      t.timestamps
    end
    add_index :post_qualification_requirements, [ :post_id, :qualification_id ], unique: true,
      name: "index_post_qualification_requirements_on_post_and_qualification"
  end
end
