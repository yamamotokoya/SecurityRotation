class AddUniqueIndexToStaffsEmployeeNumber < ActiveRecord::Migration[8.1]
  def up
    # 空文字はNULLと違い一意制約に引っかかる(SQLiteはNULL同士は重複とみなさない
    # が空文字同士は重複とみなす)ため、既存の空文字は先にNULLへ寄せておく
    execute "UPDATE staffs SET employee_number = NULL WHERE employee_number = ''"
    add_index :staffs, :employee_number, unique: true
  end

  def down
    remove_index :staffs, :employee_number
  end
end
