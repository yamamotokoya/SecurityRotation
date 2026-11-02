require "test_helper"

class BillingTest < ActionDispatch::IntegrationTest
  STRIPE_ENV = { "STRIPE_SECRET_KEY" => "sk_test_dummy", "STRIPE_WEBHOOK_SECRET" => "whsec_test", "STRIPE_PRICE_ID" => "price_test" }.freeze

  setup do
    @saved_env = STRIPE_ENV.keys.index_with { |k| ENV[k] }
    ENV.update(STRIPE_ENV)
    @organization = organizations(:one)
    @organization.update!(plan: "personal", trial_ends_at: 10.days.from_now)
    users(:one).update!(email_verified_at: Time.current)
  end

  teardown { @saved_env.each { |k, v| ENV[k] = v } }

  def fake_subscription(status:, organization_id: @organization.id)
    Stripe::Subscription.construct_from(
      id: "sub_123", status:, customer: "cus_123", metadata: { organization_id: organization_id.to_s },
      items: { data: [ { current_period_end: 30.days.from_now.to_i } ] }
    )
  end

  def post_webhook(payload, secret: STRIPE_ENV["STRIPE_WEBHOOK_SECRET"])
    body = payload.to_json
    timestamp = Time.now.to_i
    signature = Stripe::Webhook::Signature.compute_signature(Time.at(timestamp), body, secret)
    post stripe_webhook_url, params: body, headers: { "Stripe-Signature" => "t=#{timestamp},v1=#{signature}", "CONTENT_TYPE" => "application/json" }
  end

  def subscription_event(type)
    { id: "evt_1", object: "event", type:, data: { object: { id: "sub_123", object: "subscription" } } }
  end

  test "お支払いの登録で Stripe の支払い画面へ移り、お試しの終わりまで請求しない" do
    sign_in_as users(:one)
    captured = nil
    fake = ->(params) { captured = params; Stripe::Checkout::Session.construct_from(url: "https://checkout.stripe.com/c/test") }
    Stripe::Checkout::Session.stub(:create, fake) { post checkout_billing_url }

    assert_redirected_to "https://checkout.stripe.com/c/test"
    assert_equal "subscription", captured[:mode]
    assert_equal "price_test", captured[:line_items].first[:price]
    assert_equal @organization.trial_ends_at.to_i, captured[:subscription_data][:trial_end]
    assert_equal @organization.id, captured[:client_reference_id]
  end

  test "メールアドレスの確認が済むまでは支払いを登録できない" do
    users(:one).update!(email_verified_at: nil)
    sign_in_as users(:one)
    post checkout_billing_url
    assert_redirected_to billing_url
    assert_match "メールアドレスの確認", flash[:alert]
  end

  test "キーが入っていなければ支払いの画面は準備中と出る" do
    ENV.delete("STRIPE_PRICE_ID")
    sign_in_as users(:one)
    get billing_url
    assert_match "準備中", response.body
  end

  test "現場の責任者は支払いの画面を開けない" do
    sign_in_as users(:two)
    get billing_url
    assert_redirected_to root_url
  end

  test "Webhook: 支払いの登録で会社が支払い済みになり、何度届いても同じ。解約で上限が戻る" do
    @organization.update!(trial_ends_at: 1.day.ago)
    assert @organization.free_tier?

    Stripe::Subscription.stub(:retrieve, fake_subscription(status: "active")) do
      2.times do
        post_webhook({ id: "evt_0", object: "event", type: "checkout.session.completed",
                       data: { object: { id: "cs_1", object: "checkout.session", client_reference_id: @organization.id.to_s,
                                         customer: "cus_123", subscription: "sub_123" } } })
        assert_response :ok
      end
    end
    @organization.reload
    assert @organization.paid?
    assert_equal "cus_123", @organization.stripe_customer_id
    assert_nil AttendanceLimit.new(organization: @organization).limit

    Stripe::Subscription.stub(:retrieve, fake_subscription(status: "canceled")) do
      post_webhook(subscription_event("customer.subscription.deleted"))
    end
    assert @organization.reload.free_tier?
  end

  test "Webhook: 署名が違えば 400 で、何も変えない" do
    post_webhook(subscription_event("customer.subscription.updated"), secret: "whsec_wrong")
    assert_response :bad_request
    assert_nil @organization.reload.subscription_status
  end
end
