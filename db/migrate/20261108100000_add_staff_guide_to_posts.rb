# 配置場所の「スタッフ向けの説明」。応援で初めて来たスタッフが、共有リンクから
# 自分の持ち場で何をするかを読めるようにする。備考(notes)は責任者向けのメモのままで、別に持つ
class AddStaffGuideToPosts < ActiveRecord::Migration[8.1]
  def change
    add_column :posts, :staff_guide, :text
  end
end
