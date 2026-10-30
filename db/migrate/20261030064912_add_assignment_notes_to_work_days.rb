class AddAssignmentNotesToWorkDays < ActiveRecord::Migration[8.1]
  def change
    # 自動配置の理由と警告 { "ポストID" => { "reasons" => {...}, "warnings" => [...] } }
    add_column :work_days, :assignment_notes, :json, default: {}, null: false
  end
end
