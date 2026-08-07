class AddCustomTitleToScheduleSlots < ActiveRecord::Migration[8.1]
  def change
    add_column :schedule_slots, :custom_title, :string
  end
end
