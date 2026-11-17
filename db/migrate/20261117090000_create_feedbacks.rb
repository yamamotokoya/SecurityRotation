# 使っている人の声(Feedback の先頭)。個人プランの管理者が、配置・時間割の画面の下の欄から送る一言。
# 1人1回だけ(user_id を一意に)。ユーザーを消しても声は残す(user_id を空にし、送った人のアドレスは文字で残る)
class CreateFeedbacks < ActiveRecord::Migration[8.1]
  def change
    create_table :feedbacks do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :user, foreign_key: { on_delete: :nullify }, index: { unique: true }
      t.string :email_address, null: false # 送った人のアドレス(送ったときのもの)
      t.text :body, null: false
      t.boolean :contact_ok, null: false, default: false # くわしく聞くためにメールで連絡してよいか
      t.string :plan_status, null: false # 送ったときの状態: trial / paid / free
      t.integer :days_since_signup # 申し込んだ日から何日たってから送ったか
      t.timestamps
    end
    add_index :feedbacks, :created_at
  end
end
