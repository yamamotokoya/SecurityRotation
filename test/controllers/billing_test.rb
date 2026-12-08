require "test_helper"

class BillingTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  STRIPE_ENV = { "STRIPE_SECRET_KEY" => "sk_test_dummy", "STRIPE_WEBHOOK_SECRET" => "whsec_test", "STRIPE_PRICE_ID" => "price_test" }.freeze

  setup do
    @saved_env = STRIPE_ENV.keys.index_with { |k| ENV[k] }
    ENV.update(STRIPE_ENV)
    @organization = organizations(:one)
    @organization.update!(plan: "personal", trial_ends_at: 10.days.from_now)
    users(:one).update!(email_verified_at: Time.current)
  end

  teardown { @saved_env.each { |k, v| ENV[k] = v } }

  PERIOD_END = Time.zone.local(2026, 12, 7, 9, 0)

  def fake_subscription(status:, organization_id: @organization.id, **extra)
    Stripe::Subscription.construct_from(
      id: "sub_123", status:, customer: "cus_123", metadata: { organization_id: organization_id.to_s },
      items: { data: [ { current_period_end: PERIOD_END.to_i } ] }, **extra
    )
  end

  def sync_with(subscription)
    Stripe::Subscription.stub(:retrieve, subscription) { post_webhook(subscription_event("customer.subscription.updated")) }
    assert_response :ok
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

  # 2026-12-08 に個人プランの新規受付を終了(Organization の先頭)
  test "個人プランの新規受付は終了: 定期支払いを持たない会社(試用中・無料・解約した会社)の checkout は Stripe に送らず、会社に渡す1枚へ回す" do
    sign_in_as users(:one)
    no_stripe = ->(_) { flunk "Stripe に送ってはいけない" }
    [
      { trial_ends_at: 10.days.from_now },                                      # 試用中
      { trial_ends_at: 1.day.ago },                                             # 無料
      { trial_ends_at: 1.day.ago, subscription_status: "canceled", stripe_customer_id: "cus_123" }, # 解約した会社
      { trial_ends_at: 1.day.ago, subscription_status: "incomplete" }           # 支払いが済んでいない
    ].each do |attrs|
      @organization.update!(attrs)
      Stripe::Checkout::Session.stub(:create, no_stripe) { post checkout_billing_url }
      assert_redirected_to for_company_url, attrs.inspect
      assert_match "個人プランの新しいお申し込みは終了しました", flash[:notice]
    end
  end

  test "メールアドレスの確認が済んでいなくても、個人プランの新規の申し込みは受け付けない" do
    users(:one).update!(email_verified_at: nil)
    sign_in_as users(:one)
    Stripe::Checkout::Session.stub(:create, ->(_) { flunk "Stripe に送ってはいけない" }) { post checkout_billing_url }
    assert_redirected_to for_company_url
  end

  test "既存の支払い中の個人プランの会社: checkout は登録済みと出すだけで、Stripe に二重に申し込まない" do
    @organization.update!(trial_ends_at: 1.day.ago, subscription_status: "active", stripe_customer_id: "cus_123", stripe_subscription_id: "sub_123")
    sign_in_as users(:one)
    Stripe::Checkout::Session.stub(:create, ->(_) { flunk "Stripe に送ってはいけない" }) { post checkout_billing_url }
    assert_redirected_to billing_url
    assert_equal "お支払いは登録済みです。", flash[:notice]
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

  test "試用中・無料の会社の支払いの画面: 個人プラン・月500円・カードの登録を出さず、法人プランの申し込みをオレンジのボタンにする" do
    sign_in_as users(:one)
    [ 10.days.from_now, 1.day.ago ].each do |ends_at|
      @organization.update!(trial_ends_at: ends_at)
      get billing_url
      assert_no_match "個人プラン", response.body
      assert_no_match "月#{Organization::MONTHLY_PRICE_YEN}円", response.body
      assert_no_match "お支払いを登録する", response.body
      assert_no_match "初年度", response.body
      assert_select "form[action=?]", checkout_billing_path, count: 0
      assert_match "使い慣れたデータのまま、会社の契約へ。", response.body
      assert_match "98,000円", response.body
      assert_select "a.btn-primary[href=?]", apply_path(type: "corporate"), count: 1
      assert_select ".btn-primary", count: 1
      assert_select "a[href=?]", for_company_path
    end
  end

  test "既存の支払い中の個人プランの会社: 支払いの画面は今まで通り、20人まで・お支払いの管理・年払いの値引きの案内が出る" do
    @organization.update!(trial_ends_at: 1.day.ago, subscription_status: "active", stripe_customer_id: "cus_123",
                          current_period_end: PERIOD_END)
    sign_in_as users(:one)
    get billing_url
    assert_match "個人プラン（月#{Organization::MONTHLY_PRICE_YEN}円・1日の出勤#{Organization::PERSONAL_ATTENDANCE_LIMIT}人まで）", response.body
    assert_match "次の支払い日", response.body
    assert_select "form[action=?]", portal_billing_path
    assert_match "初年度 9,800円引き", response.body
    assert_match "個人プランの月額のお支払いは運営者が止めます", response.body
    assert_equal Organization::PERSONAL_ATTENDANCE_LIMIT, @organization.reload.attendance_limit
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

  test "お試し中の上の帯は、法人プランへの案内。個人プランの金額は出さない。支払いを登録済みの会社には出さない" do
    sign_in_as users(:one)
    get billing_url
    assert_select ".account-notice a", text: "法人プランについて"
    assert_select ".account-notice", text: /#{Organization::MONTHLY_PRICE_YEN}円/, count: 0
    assert_select ".account-notice a", text: "お支払いの登録", count: 0

    @organization.update!(subscription_status: "trialing")
    get billing_url
    assert_select ".account-notice a", text: "法人プランについて", count: 0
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

  test "Webhook: お試し中に「期間の終わりに解約」すると解約予定になり、画面に終わる日が出て次の支払い日は出ない" do
    @organization.update!(subscription_status: "trialing", current_period_end: PERIOD_END)
    sync_with(fake_subscription(status: "trialing", cancel_at_period_end: true, cancel_at: PERIOD_END.to_i))

    @organization.reload
    assert @organization.cancel_at_period_end?
    assert_equal PERIOD_END, @organization.cancel_at
    assert @organization.in_trial?, "終わる日まではお試しのまま"
    assert @organization.paid?

    sign_in_as users(:one)
    get billing_url
    assert_match "解約の手続きが済んでいます。", response.body
    assert_match "お試しは2026年12月7日まで今のまま使えます。お試しのあとの請求はありません。", response.body
    assert_match "続けたいときは、期間が終わる前に「お支払いの管理」から解約を取り消してください。", response.body
    assert_match "期間が終わったあとは個人プランに申し込み直せません", response.body
    assert_no_match "次の支払い日", response.body
    assert_no_match "お試しのあとは個人プラン", response.body
    assert_select ".account-notice", text: /解約の手続きが済んでいるので、お試しのあとの請求はありません/
    assert_select ".account-notice a", text: "お支払いの登録", count: 0
  end

  test "Webhook: 支払い中に解約予定になると、終わる日まで個人プランのままで、帯に終わる日が出る" do
    @organization.update!(trial_ends_at: 10.days.ago, subscription_status: "active", current_period_end: PERIOD_END)
    sync_with(fake_subscription(status: "active", cancel_at_period_end: true, cancel_at: PERIOD_END.to_i))

    @organization.reload
    assert @organization.personal_paid?
    assert_equal Organization::PERSONAL_ATTENDANCE_LIMIT, @organization.attendance_limit

    sign_in_as users(:one)
    get billing_url
    assert_select ".pill", text: "解約予定"
    assert_match "2026年12月7日まで今のまま使えます。それ以降の請求はありません。", response.body
    assert_no_match "次の支払い日", response.body
    assert_select ".account-notice", text: /個人プランは12月7日で終わります（解約の手続き済み）/
  end

  test "Webhook: cancel_at_period_end が無く cancel_at だけでも解約予定。cancel_at が無ければ期間の終わりを使う" do
    @organization.update!(subscription_status: "active")
    sync_with(fake_subscription(status: "active", cancel_at: (PERIOD_END - 1.day).to_i))
    assert @organization.reload.cancel_scheduled?
    assert_equal PERIOD_END - 1.day, @organization.cancel_at

    @organization.update!(cancel_at_period_end: false, cancel_at: nil)
    sync_with(fake_subscription(status: "active", cancel_at_period_end: true, cancel_at: nil))
    assert @organization.reload.cancel_scheduled?
    assert_equal PERIOD_END, @organization.cancel_at
  end

  test "Webhook: 解約予定になったときだけ管理者にメールを1通。同じ通知の2回目では送らない" do
    @organization.update!(subscription_status: "active", current_period_end: PERIOD_END)
    canceling = fake_subscription(status: "active", cancel_at_period_end: true, cancel_at: PERIOD_END.to_i)

    assert_emails 1 do
      perform_enqueued_jobs { 2.times { sync_with(canceling) } }
    end
    mail = ActionMailer::Base.deliveries.last
    assert_equal [ users(:one).email_address ], mail.to, "現場の責任者には送らない"
    assert_equal "【ローテポン】解約を受け付けました", mail.subject
    assert_match "2026年12月7日まで、今のまま使えます。", mail.text_part.body.to_s
    assert_match "それ以降の請求はありません。", mail.text_part.body.to_s
  end

  test "Webhook: 解約予定を取り消すとメールが1通届き、次の支払い日の表示に戻る" do
    @organization.update!(subscription_status: "active", current_period_end: PERIOD_END, cancel_at_period_end: true, cancel_at: PERIOD_END)
    users(:one).update!(email_verified_at: nil) # 確認前でも送る

    assert_emails 1 do
      perform_enqueued_jobs { 2.times { sync_with(fake_subscription(status: "active", cancel_at_period_end: false, cancel_at: nil)) } }
    end
    mail = ActionMailer::Base.deliveries.last
    assert_equal "【ローテポン】解約を取り消しました", mail.subject
    assert_match "次のお支払い日は2026年12月7日です。", mail.text_part.body.to_s

    @organization.reload
    assert_not @organization.cancel_at_period_end?
    assert_nil @organization.cancel_at
    users(:one).update!(email_verified_at: Time.current)
    sign_in_as users(:one)
    get billing_url
    assert_match "次の支払い日:</strong> 2026年12月7日", response.body
    assert_no_match "解約の手続きが済んでいます", response.body
  end

  test "Webhook: 最初の作成で解約予定でなければメールは送らない" do
    assert_no_emails do
      perform_enqueued_jobs do
        Stripe::Subscription.stub(:retrieve, fake_subscription(status: "trialing", cancel_at_period_end: false)) do
          post_webhook(subscription_event("customer.subscription.created"))
        end
      end
    end
    assert_not @organization.reload.cancel_at_period_end?
  end

  test "Webhook: 終わる日に解約が届くと無料プランになり、取り消しのメールは送らない" do
    @organization.update!(trial_ends_at: 40.days.ago, subscription_status: "active", current_period_end: PERIOD_END,
                          cancel_at_period_end: true, cancel_at: PERIOD_END)
    assert_no_emails do
      perform_enqueued_jobs do
        Stripe::Subscription.stub(:retrieve, fake_subscription(status: "canceled", cancel_at_period_end: true, cancel_at: PERIOD_END.to_i)) do
          post_webhook(subscription_event("customer.subscription.deleted"))
        end
      end
    end
    @organization.reload
    assert @organization.free_tier?
    assert_not @organization.cancel_scheduled?

    sign_in_as users(:one)
    get billing_url
    assert_no_match "解約の手続きが済んでいます", response.body
    assert_select ".account-notice", text: /無料プラン/
  end

  test "法人: お支払いの管理(Stripe の画面)のボタンと案内を出さず、メールのボタンだけを出す" do
    @organization.update!(plan: "corporate", subscription_status: "active", stripe_customer_id: "cus_123", stripe_subscription_id: "sub_123")
    sign_in_as users(:one)
    get billing_url
    assert_response :success
    assert_select "form[action=?]", portal_billing_path, count: 0
    assert_no_match "Stripe（決済サービス）の画面で行えます", response.body
    assert_includes response.body, "契約の内容・請求書・解約についてのご連絡は、メールでお願いします。"
    assert_includes response.body, "カードの変更や領収書が必要なときも、メールでご連絡ください。"
    assert_select "a[href^='mailto:']", text: "運営者にメールする"
  end

  test "法人: portal を直接 POST しても Stripe の画面を開かず、支払いの画面へ戻す" do
    @organization.update!(plan: "corporate", subscription_status: "active", stripe_customer_id: "cus_123")
    sign_in_as users(:one)
    opened = false
    Stripe::BillingPortal::Session.stub(:create, ->(**) { opened = true }) do
      post portal_billing_url
    end
    assert_not opened
    assert_redirected_to billing_path
    assert_equal "法人プランの契約・請求書・解約については、メールでご連絡ください。", flash[:notice]
  end

  test "個人・complimentary は今まで通り portal から Stripe の画面を開ける" do
    portal = Stripe::BillingPortal::Session.construct_from(url: "https://billing.stripe.test/session")
    %w[personal complimentary].each do |plan|
      @organization.update!(plan:, subscription_status: "active", stripe_customer_id: "cus_123")
      sign_in_as users(:one)
      Stripe::BillingPortal::Session.stub(:create, portal) { post portal_billing_url }
      assert_redirected_to "https://billing.stripe.test/session", plan
    end
  end

  test "2026-12-08 より前に Checkout を始めていた会社: アンケートで延ばしたあとに申し込みが済んでも、延ばす前の試用の終わりで請求しないよう Stripe をずらす" do
    signup_date = Date.current - 9
    @organization.update!(trial_started_at: signup_date.in_time_zone, trial_ends_at: Organization.trial_end_for(signup_date, 14))
    old_end = Organization.trial_end_for(signup_date, 14).to_i

    # 支払いの画面を開いたまま、アンケートに答えて延ばす(このときはまだ定期支払いが無いので Stripe は触らない)
    assert @organization.reload.extend_trial!

    # そのあと Checkout が済み、延ばす前の試用の終わりの定期支払いが届く → ずらすジョブを積む
    assert_enqueued_with(job: StripeTrialExtensionJob, args: [ @organization ]) do
      sync_with(fake_subscription(status: "trialing", trial_end: old_end))
    end
    assert_equal "sub_123", @organization.reload.stripe_subscription_id

    # もうずれている・延ばしていない・請求済みなら積まない
    assert_no_enqueued_jobs(only: StripeTrialExtensionJob) do
      sync_with(fake_subscription(status: "trialing", trial_end: @organization.trial_ends_at.to_i))
      sync_with(fake_subscription(status: "active", trial_end: nil))
      @organization.update!(trial_extended_at: nil)
      sync_with(fake_subscription(status: "trialing", trial_end: old_end))
    end
  end
end
