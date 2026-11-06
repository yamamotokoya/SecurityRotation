# 法人プランの申し込み(/apply)の受付記録。運営者が見て連絡・請求書の送付・切り替えをする。
# 会社(organizations)には属さない。個人プランで使っている人はそのメールアドレスを残す
class CreateCorporateApplications < ActiveRecord::Migration[8.1]
  def change
    create_table :corporate_applications do |t|
      t.string :company_name, null: false
      t.string :office_name, null: false
      t.string :contact_name, null: false
      t.string :email_address, null: false
      t.string :phone
      t.string :billing_cycle, null: false
      t.string :payment_method, null: false
      t.string :industry
      t.string :daily_attendance
      t.string :current_account_email
      t.text :message
      t.timestamps
    end
  end
end
