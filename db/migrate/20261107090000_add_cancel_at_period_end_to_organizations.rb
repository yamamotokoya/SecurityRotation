# Stripe のカスタマーポータルで「期間の終わりに解約」したことを覚えておく。
# 終わる日までは今まで通り使えるので、支払いの状態(subscription_status)とは別に持つ
class AddCancelAtPeriodEndToOrganizations < ActiveRecord::Migration[8.1]
  def change
    add_column :organizations, :cancel_at_period_end, :boolean, default: false, null: false
    add_column :organizations, :cancel_at, :datetime
  end
end
