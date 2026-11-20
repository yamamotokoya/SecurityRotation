require "test_helper"
require "rake"
require "minitest/mock"

# rake の organizations:corporate・organizations:personal と、切り替えのときに個人プランの定期支払いを止める
# (PersonalSubscriptionStopper)。Stripe は呼ばず、スタブで返す
class OrganizationsRakeTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper

  PERSONAL_PRICE = "price_personal_test".freeze
  CORPORATE_PRICE = "price_corporate_test".freeze

  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("organizations:corporate")
    @organization = organizations(:one)
    @organization.update!(plan: "personal", trial_ends_at: 1.day.ago)
    @saved_env = ENV["STRIPE_PRICE_ID"]
    @saved_key = Stripe.api_key
    ENV["STRIPE_PRICE_ID"] = PERSONAL_PRICE
    Stripe.api_key = "sk_test_dummy"
    @updates = []
    @retrieved = []
  end

  teardown do
    ENV["STRIPE_PRICE_ID"] = @saved_env
    Stripe.api_key = @saved_key
  end

  def run_task(name, *args)
    Rake::Task[name].reenable
    capture_io { Rake::Task[name].invoke(*args) }.first
  end

  PERIOD_END = 1.month.from_now.to_i

  def fake_subscription(id: "sub_personal", status: "active", price: PERSONAL_PRICE, prices: [ price ], organization_id: @organization.id, **extra)
    Stripe::Subscription.construct_from(
      id:, status:, customer: "cus_123", metadata: { organization_id: organization_id.to_s },
      items: { object: "list", data: prices.map.with_index { |p, i| { id: "si_#{id}_#{i}", price: { id: p }, current_period_end: PERIOD_END } } },
      **extra
    )
  end

  # Stripe の一覧・取り出し・更新をスタブにして、rake を流す。更新したものは @updates に残る
  def run_corporate(list: [], retrieve: nil, update_error: nil, list_error: nil)
    lister = ->(**) { list_error ? raise(list_error) : Stripe::ListObject.construct_from(object: "list", data: list) }
    retriever = lambda do |id|
      @retrieved << id
      retrieve || raise(Stripe::InvalidRequestError.new("No such subscription: #{id}", "id"))
    end
    updater = lambda do |id, params|
      raise update_error if update_error

      @updates << [ id, params ]
      fake_subscription(id:, cancel_at_period_end: true)
    end
    Stripe::Subscription.stub(:list, lister) do
      Stripe::Subscription.stub(:retrieve, retriever) do
        Stripe::Subscription.stub(:update, updater) do
          run_task("organizations:corporate", @organization.id.to_s)
        end
      end
    end
  end

  def paying!(subscription_id: "sub_personal")
    @organization.update!(subscription_status: "active", stripe_customer_id: "cus_123", stripe_subscription_id: subscription_id)
  end

  test "一覧に見本(登録なしのお試し)は並べず、数だけ出す。見本は切り替えられない" do
    demo = DemoSite.create!.organization
    output = run_task("organizations:list")
    assert_match "会社1", output
    assert_no_match "ID #{demo.id}「", output
    assert_match "見本（登録なしのお試し）が1社", output

    assert_raises(SystemExit) { capture_io { Rake::Task["organizations:corporate"].reenable; Rake::Task["organizations:corporate"].invoke(demo.id.to_s) } }
    assert demo.reload.personal?
  end

  test "法人プランに切り替え、個人プランに戻せる" do
    output = run_task("organizations:corporate", @organization.id.to_s)
    assert @organization.reload.corporate?
    assert_match "法人プランに切り替えました", output
    assert_match "会社1", output
    assert_match "個人プランのカードの登録はありません", output

    output = run_task("organizations:personal", @organization.id.to_s)
    assert @organization.reload.personal?
    assert_match "個人プランに戻しました", output
    assert_match "上限より多い", output
    assert_match "使えるのは、いちばん先に作った現場と、いちばん先に登録した管理者だけです", output
    assert_match "法人プランに戻すまで使えません", output
    assert_no_match "新しく追加はできません", output
  end

  test "個人プランの定期支払いを、期間の終わりに解約するようにする(すぐには解約しない)" do
    paying!
    output = run_corporate(list: [ fake_subscription ])
    assert @organization.reload.corporate?
    assert_equal [ [ "sub_personal", { cancel_at_period_end: true } ] ], @updates
    assert_match "期間の終わりに解約するようにしました", output
    assert_no_match "注意:", output
  end

  test "法人の料金の定期支払い(個人プランと別の price)と、終わったもの・別の会社のものは止めない" do
    paying!
    output = run_corporate(list: [
      fake_subscription,
      fake_subscription(id: "sub_corporate", price: CORPORATE_PRICE, organization_id: ""),
      fake_subscription(id: "sub_old", status: "canceled"),
      fake_subscription(id: "sub_other", organization_id: organizations(:other).id)
    ])
    assert_equal [ "sub_personal" ], @updates.map(&:first)
    assert_match "そのままにしました: 定期支払い sub_corporate", output
    assert_no_match "注意: この会社の定期支払い sub_corporate", output
    assert_match "sub_other は別の会社", output
    assert_no_match "sub_old", output
  end

  test "顧客の一覧に無くても、会社に保存した定期支払いを確かめる" do
    @organization.update!(subscription_status: "trialing", stripe_subscription_id: "sub_personal")
    output = run_corporate(retrieve: fake_subscription(status: "trialing"))
    assert_equal [ "sub_personal" ], @updates.map(&:first)
    assert_match "期間の終わりに解約", output
  end

  test "2回流しても大丈夫(解約予定のものは更新しない)" do
    paying!
    output = run_corporate(list: [ fake_subscription(cancel_at_period_end: true, cancel_at: PERIOD_END) ])
    assert_empty @updates
    assert_match "すでに解約予定です", output
    assert @organization.reload.corporate?
  end

  test "Stripe に届かなくても法人には切り替え、止まっていないものを注意で出す" do
    paying!
    output = run_corporate(list_error: Stripe::APIConnectionError.new("接続できません"))
    assert @organization.reload.corporate?
    assert_match "注意: Stripe から定期支払いを読めませんでした", output
    assert_match "cus_123", output
    assert_match "止まっていません", output

    output = run_corporate(list: [ fake_subscription ], update_error: Stripe::InvalidRequestError.new("No such subscription", "id"))
    assert_match "注意: 個人プランの定期支払い sub_personal を止められませんでした", output
    assert_match "Stripe のダッシュボードで解約してください", output
  end

  test "個人プランの price が設定に無いときは、見分けられないので何も止めない" do
    paying!
    ENV["STRIPE_PRICE_ID"] = nil
    output = run_corporate(list: [ fake_subscription ])
    assert_empty @updates
    assert @organization.reload.corporate?
    assert_match "注意: Stripe の鍵か個人プランの price", output
  end

  test "止めたあとの解約予定の Webhook では、法人になった会社にお知らせのメールを送らず、上限なしのまま" do
    paying!
    run_corporate(list: [ fake_subscription ])
    scheduled = fake_subscription(cancel_at_period_end: true, cancel_at: 1.month.from_now.to_i)
    assert_no_enqueued_emails do
      Stripe::Subscription.stub(:retrieve, scheduled) { StripeSubscriptionSync.call("sub_personal") }
      Stripe::Subscription.stub(:retrieve, fake_subscription(status: "canceled")) { StripeSubscriptionSync.call("sub_personal") }
    end
    @organization.reload
    assert @organization.corporate?
    assert_equal "canceled", @organization.subscription_status
    assert @organization.unlimited?
    assert_nil @organization.attendance_limit
  end

  test "支払いの再試行中(past_due)・未払い(unpaid)の個人プランも止める" do
    paying!(subscription_id: "sub_past_due")
    run_corporate(list: [ fake_subscription(id: "sub_past_due", status: "past_due"), fake_subscription(id: "sub_unpaid", status: "unpaid") ])
    assert_equal %w[sub_past_due sub_unpaid], @updates.map(&:first)
  end

  test "この会社のものなのに個人プランと別の price が混ざっていたら、止めずに注意を出す" do
    paying!(subscription_id: "sub_saved")
    output = run_corporate(list: [
      fake_subscription(prices: [ PERSONAL_PRICE, CORPORATE_PRICE ]),
      fake_subscription(id: "sub_saved", price: CORPORATE_PRICE, organization_id: "")
    ])
    assert_empty @updates
    assert_match "注意: この会社の定期支払い sub_personal に、個人プランと別の price", output
    assert_match "注意: この会社の定期支払い sub_saved に、個人プランと別の price", output
    assert @organization.reload.corporate?
  end

  test "incomplete・paused は止めずに注意を出す" do
    paying!(subscription_id: "sub_incomplete")
    output = run_corporate(list: [ fake_subscription(id: "sub_incomplete", status: "incomplete"), fake_subscription(id: "sub_paused", status: "paused") ])
    assert_empty @updates
    assert_match "注意: incomplete の定期支払い sub_incomplete があります。Stripe で確かめて解約してください。", output
    assert_match "注意: paused の定期支払い sub_paused があります。Stripe で確かめて解約してください。", output
  end

  test "保存した定期支払いが顧客の一覧と重なっても、更新は1回" do
    paying!
    run_corporate(list: [ fake_subscription ], retrieve: fake_subscription)
    assert_empty @retrieved
    assert_equal [ "sub_personal" ], @updates.map(&:first)
  end

  test "解約の日が今の期間の終わり(明細の current_period_end)より後なら、期間の終わりに解約するように直す" do
    paying!
    output = run_corporate(list: [ fake_subscription(cancel_at: PERIOD_END + 30.days.to_i) ])
    assert_equal [ [ "sub_personal", { cancel_at_period_end: true } ] ], @updates
    assert_match "期間の終わりに解約するように直します", output

    @updates.clear
    output = run_corporate(list: [ fake_subscription(cancel_at: PERIOD_END) ])
    assert_empty @updates
    assert_match "すでに解約予定です", output
  end

  test "止めたあとに解約が取り消された Webhook でも、法人になった会社にはメールを送らない" do
    paying!
    run_corporate(list: [ fake_subscription ])
    scheduled = fake_subscription(cancel_at_period_end: true, cancel_at: PERIOD_END)
    reverted = fake_subscription(cancel_at_period_end: false, cancel_at: nil)
    assert_no_enqueued_emails do
      Stripe::Subscription.stub(:retrieve, scheduled) { StripeSubscriptionSync.call("sub_personal") }
      assert @organization.reload.cancel_scheduled?
      Stripe::Subscription.stub(:retrieve, reverted) { StripeSubscriptionSync.call("sub_personal") }
    end
    assert_not @organization.reload.cancel_scheduled?
    assert @organization.corporate?
  end
end
