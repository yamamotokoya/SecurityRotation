# 「使ってみてどうですか」の欄を「閉じる」で閉じた日時。入っている人には欄を出さない(Feedback の先頭)
class AddFeedbackDismissedAtToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :feedback_dismissed_at, :datetime
  end
end
