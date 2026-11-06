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

  test "個人プランの画面に、20人まで・ログイン1人と、法人プランの案内と申し込みのリンクが出る" do
    sign_in_as users(:one)
    get billing_url
    assert_match "1日の出勤は20人まで", response.body
    assert_match "使い慣れたデータのまま、会社の契約へ。", response.body
    assert_match "初年度 9,800円引き", response.body
    assert_match "98,000円", response.body
    assert_select "a[href=?]", apply_path(type: "corporate")
  end

  test "法人プランの会社は「法人プラン」と出て、カードの登録には進めない" do
    @organization.update!(plan: "corporate")
    sign_in_as users(:one)
    get billing_url
    assert_match "法人プラン（現場・出勤の人数・ログインできる人の上限なし）", response.body
    assert_no_match "お支払いを登録する", response.body

    Stripe::Checkout::Session.stub(:create, ->(_) { flunk "Stripe に送ってはいけない" }) { post checkout_billing_url }
    assert_redirected_to billing_url
  end

  test "法人プランでもカードで払っていれば、お支払いの管理のボタンが残る" do
    @organization.update!(plan: "corporate", subscription_status: "active", stripe_customer_id: "cus_123")
    sign_in_as users(:one)
    get billing_url
    assert_match "お支払いの管理（カード・領収書・解約）", response.body
  end

  test "お試し中に支払いを登録済みなら、上の帯に「お支払いの登録」を出さない" do
    sign_in_as users(:one)
    get billing_url
    assert_select ".account-notice a", text: "お支払いの登録"

    @organization.update!(subscription_status: "trialing")
    get billing_url
    assert_select ".account-notice a", text: "お支払いの登録", count: 0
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
    assert_equal Organization::PERSONAL_ATTENDANCE_LIMIT, AttendanceLimit.new(organization: @organization).limit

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
