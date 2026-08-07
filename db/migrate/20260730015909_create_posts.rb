class CreatePosts < ActiveRecord::Migration[8.1]
  def change
    create_table :posts do |t|
      t.string :name
      t.integer :required_count
      t.integer :min_score
      t.text :notes

      t.timestamps
    end
  end
end
