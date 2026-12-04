class ChangeEndTimeNullableInRotationGroupTimeRules < ActiveRecord::Migration[7.0]
  def change
    change_column_null :rotation_group_time_rules, :end_time, true
  end
end
