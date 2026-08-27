class AddUntilFullRotationToRotationGroupTimeRules < ActiveRecord::Migration[8.1]
  def change
    add_column :rotation_group_time_rules, :until_full_rotation, :boolean
  end
end
