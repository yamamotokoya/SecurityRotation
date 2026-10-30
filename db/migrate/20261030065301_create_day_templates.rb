class CreateDayTemplates < ActiveRecord::Migration[8.1]
  def change
    # 「平日」「イベント日」のような、その日に必要な配置場所の組み合わせのひな形
    create_table :day_templates do |t|
      t.string :name, null: false
      t.timestamps
    end
    add_index :day_templates, :name, unique: true

    create_table :day_template_posts do |t|
      t.references :day_template, null: false, foreign_key: true
      t.references :post, null: false, foreign_key: true
      t.timestamps
    end
    add_index :day_template_posts, [ :day_template_id, :post_id ], unique: true
  end
end
