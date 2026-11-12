# スタッフを会社の名簿から消しても、出勤の記録は残す(WorkHistory の先頭)。
# 消すときに、その人の社員番号・氏名などの控えを出勤の記録に書き、staff_id を空にする。
# 今ある行は今のまま(控えの列は空、staff_id もそのまま)。足す列はどれも空でよい
class AddRetiredCopyToWorkHistories < ActiveRecord::Migration[8.1]
  def change
    add_column :work_histories, :staff_name, :string
    add_column :work_histories, :employee_number, :string
    add_column :work_histories, :staff_type, :string
    add_column :work_histories, :branch_name, :string
    add_column :work_histories, :retired_on, :date
    change_column_null :work_histories, :staff_id, true
  end
end
