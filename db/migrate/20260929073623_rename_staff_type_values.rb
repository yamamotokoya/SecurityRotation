class RenameStaffTypeValues < ActiveRecord::Migration[8.1]
  # staffs.staff_type の表記を「常勤／応援」→「社員／アルバイト」に変更する。
  # コード側のロジック(Staff#today_score等)も新しい表記でチェックするように
  # 変更したため、既存データも合わせて書き換えないと、既存スタッフが
  # 常勤(社員)扱いされなくなってしまう。
  def up
    execute "UPDATE staffs SET staff_type = '社員' WHERE staff_type = '常勤'"
    execute "UPDATE staffs SET staff_type = 'アルバイト' WHERE staff_type = '応援'"
  end

  def down
    execute "UPDATE staffs SET staff_type = '常勤' WHERE staff_type = '社員'"
    execute "UPDATE staffs SET staff_type = '応援' WHERE staff_type = 'アルバイト'"
  end
end
