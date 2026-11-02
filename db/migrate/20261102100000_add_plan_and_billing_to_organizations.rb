# 個人で申し込めるようにするための、会社のプランと支払いの状態。
# 今ある会社(サービスの持ち主)は complimentary(上限なし・支払いなし)にする。
class AddPlanAndBillingToOrganizations < ActiveRecord::Migration[8.1]
  def change
    change_table :organizations, bulk: true do |t|
      t.string :plan, null: false, default: "personal"
      t.boolean :show_share_footer, null: false, default: true
      t.datetime :trial_ends_at
      t.string :stripe_customer_id, index: { unique: true }
      t.string :stripe_subscription_id, index: { unique: true }
      t.string :subscription_status
      t.datetime :current_period_end
    end
    add_column :users, :email_verified_at, :datetime

    reversible do |dir|
      dir.up { execute "UPDATE organizations SET plan = 'complimentary'" }
    end
  end
end
