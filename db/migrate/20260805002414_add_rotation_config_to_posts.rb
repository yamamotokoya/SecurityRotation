class AddRotationConfigToPosts < ActiveRecord::Migration[8.1]
  def change
    add_column :posts, :rotation_type, :string
    add_column :posts, :rotation_group_code, :string
  end
end
