class AddSlotTypeToScheduleOverridesAndMakePostOptional < ActiveRecord::Migration[8.1]
  def change
    # duty(0)/rest(1)/standby(2)。既定はduty=通常通り配置場所を指定する例外。
    add_column :schedule_overrides, :slot_type, :integer, null: false, default: 0

    # 休憩(rest)を例外配置として指定できるように、配置場所は任意にする
    change_column_null :schedule_overrides, :post_id, true
  end
end
