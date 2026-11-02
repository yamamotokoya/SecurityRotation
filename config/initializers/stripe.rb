# 月額の支払い(Stripe)。キーは環境変数で渡す(本番は Kamal のシークレット、開発は .env)。
# 3つそろうまでは支払いの画面を「準備中」にする(Billing.configured?)。
Stripe.api_key = ENV["STRIPE_SECRET_KEY"]

module Billing
  def self.configured?
    %w[STRIPE_SECRET_KEY STRIPE_WEBHOOK_SECRET STRIPE_PRICE_ID].all? { |key| ENV[key].present? }
  end

  def self.price_id = ENV["STRIPE_PRICE_ID"]
  def self.webhook_secret = ENV["STRIPE_WEBHOOK_SECRET"]
end
