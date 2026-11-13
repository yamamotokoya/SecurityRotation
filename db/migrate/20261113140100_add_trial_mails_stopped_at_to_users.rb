# 試用中の案内メールを止めた日時(メールの「この案内メールを止める」のリンクから)。
# 入っている人には試用の案内メールを送らない。パスワード・お支払いなどのメールは止めない
class AddTrialMailsStoppedAtToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :trial_mails_stopped_at, :datetime
  end
end
