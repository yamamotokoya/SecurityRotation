class AddRotationSequenceToRotationGroups < ActiveRecord::Migration[8.1]
  def change
    add_column :rotation_groups, :rotation_sequence, :text
  end
end
