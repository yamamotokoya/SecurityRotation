require "test_helper"

# 試用のあとにプランを選ぶ画面(Organization の先頭・PlanChoicesController)
class PlanChoicesTest < ActionDispatch::IntegrationTest
  setup do
    @organization = organizations(:one)
    # 15日目(試用は昨日の終わりまで)
    signup_date = Date.current - 14
    @organization.update!(plan: "personal", trial_started_at: signup_date.in_time_zone + 10.hours,
                          trial_ends_at: Organization.trial_end_for(signup_date, Organization::TRIAL_DAYS))
  end

  def attend!(count, date: Date.current - 2)
    Current.set(site: sites(:one)) do
      count.times { |i| Staff.create!(name: "出勤#{i}", employee_number: "P#{date}-#{i}").work_histories.create!(work_date: date) }
    end
  end

  test "試用が終わって最初に画面を開くと、1回だけ選ぶ画面へ移る。そのあとは帯に「プランを選ぶ」" do
    sign_in_as users(:one)
    get rotation_path
    assert_redirected_to plan_choice_path
    follow_redirect!
    assert_response :success
    assert_select "h1", text: "試用が終わりました。これからのプランを選んでください"
    assert @organization.reload.plan_choice_shown_at.present?

    get rotation_path
    assert_response :success
    assert_select ".account-notice a[href=?]", plan_choice_path, text: "プランを選ぶ"
  end

  test "選ぶ画面: 「会社に頼む」が中心。無料は下に短く。個人プラン・月500円は出さない。法人の機能が使えなくなること・データは残ること・あとで決める" do
    sign_in_as users(:one)
    get plan_choice_path
    assert_select ".plan-choice-card", 1
    assert_select ".plan-choice-main .plan-choice-name", text: "現場で役に立ったなら、会社に頼んで法人プランで使い続ける"
    assert_select ".plan-choice-main", text: /試用中に足した現場・ログインできる人が、そのまま使えます/
    assert_select ".plan-choice-main", text: /CSV の書き出し・トラブル報告も/
    # オレンジは「会社に頼む」の1つだけ。同じカードに法人の申し込みを枠線で
    assert_select ".btn-primary", 1
    assert_select ".plan-choice-main .btn-primary", text: "会社に頼む（会社に渡す1枚を開く）"
    assert_select ".plan-choice-main form:has(.btn-primary) input[name=to][value=for_company]"
    assert_select ".plan-choice-main .btn-outline", text: "法人プランを申し込む"
    # 選べるのは「会社に頼む(法人)」と「このまま無料で使う」の2つだけ(2026-12-08 に個人プランの新規受付を終了)
    assert_select ".plan-choice-other .btn-outline", count: 1
    assert_select ".plan-choice-other .btn-outline", text: "このまま無料で使う（1日10人まで）"
    assert_select "input[name=choice][value=personal]", count: 0
    assert_not_includes response.body, "個人プラン"
    assert_not_includes response.body, "月#{Organization::MONTHLY_PRICE_YEN}円"
    assert_not_includes response.body, "#{Organization::PERSONAL_ATTENDANCE_LIMIT}人まで"
    assert_select ".plan-choice-page a[href=?]", billing_path, count: 0
    assert_select ".plan-choice-note", text: /法人の機能（2つ目からの現場・足したログインできる人・CSV の書き出し・トラブル報告）は、法人プランにするまで使えません。データは消えずに残っています。/
    assert_select "a[href=?]", rotation_path, text: "あとで決める"
  end

  test "試用中の1日の出勤の最大人数は出すが、オレンジは人数に関係なく「会社に頼む」。個人プランへ誘う文は出さない" do
    sign_in_as users(:one)
    get plan_choice_path
    assert_select ".plan-choice-max strong", text: "0人"
    assert_select ".btn-primary", text: "会社に頼む（会社に渡す1枚を開く）"

    attend!(11)
    get plan_choice_path
    assert_select ".plan-choice-max strong", text: "11人"
    assert_select ".btn-primary", text: "会社に頼む（会社に渡す1枚を開く）"
    assert_select ".plan-choice-max", text: /合っています/, count: 0

    attend!(21, date: Date.current - 5)
    get plan_choice_path
    assert_select ".plan-choice-max strong", text: "21人"
    assert_select ".btn-primary", 1
  end

  test "「会社に頼む」を押すと法人を選んだ扱いにして、会社に渡す1枚へ。帯の「プランを選ぶ」は消える" do
    sign_in_as users(:one)
    post plan_choice_path, params: { choice: "corporate", to: "for_company" }
    assert_redirected_to for_company_path
    @organization.reload
    assert_equal "corporate", @organization.plan_choice
    assert @organization.plan_chosen_at.present?
    assert @organization.personal?

    get rotation_path
    assert_response :success
    assert_select ".account-notice a[href=?]", plan_choice_path, count: 0
  end

  test "選ぶと会社に残し、法人 → 法人の申し込み、無料 → 元の画面へ。個人は受け付けない(2026-12-08 に受付終了)" do
    sign_in_as users(:one)
    post plan_choice_path, params: { choice: "corporate" }
    assert_redirected_to apply_path(type: "corporate")
    @organization.reload
    assert_equal "corporate", @organization.plan_choice
    assert @organization.plan_chosen_at.present?
    assert @organization.personal?, "選ぶだけでは法人に切り替えない(切り替えは運営者)"

    @organization.update!(plan_choice: nil, plan_chosen_at: nil)
    post plan_choice_path, params: { choice: "personal" }
    assert_redirected_to plan_choice_path
    assert_nil @organization.reload.plan_choice

    @organization.update!(plan_choice: nil, plan_chosen_at: nil)
    post plan_choice_path, params: { choice: "free" }
    assert_redirected_to rotation_path
    assert_match "無料プラン（1日の出勤10人まで）で続けます", flash[:notice]
    assert_equal "free", @organization.reload.plan_choice

    # 選んだあとは、選ぶ画面も帯も出さない
    get rotation_path
    assert_response :success
    assert_select ".account-notice a[href=?]", plan_choice_path, count: 0
    get plan_choice_path
    assert_redirected_to rotation_path
  end

  test "知らない選び方は受け付けない" do
    sign_in_as users(:one)
    post plan_choice_path, params: { choice: "complimentary" }
    assert_redirected_to plan_choice_path
    assert_nil @organization.reload.plan_choice
  end

  test "出さない: 試用中・支払いを登録した会社・法人・申し込んだ日時の無い会社。管理者でない人は選べない" do
    sign_in_as users(:one)
    @organization.update!(trial_ends_at: 3.days.from_now)
    get rotation_path
    assert_response :success
    get plan_choice_path
    assert_redirected_to rotation_path

    @organization.update!(trial_ends_at: 1.day.ago, stripe_subscription_id: "sub_test", subscription_status: "active")
    get rotation_path
    assert_response :success

    @organization.update!(stripe_subscription_id: nil, subscription_status: nil, plan: "corporate")
    get rotation_path
    assert_response :success

    @organization.update!(plan: "personal", trial_started_at: nil)
    get rotation_path
    assert_response :success
    assert_nil @organization.reload.plan_choice_shown_at

    # 現場の責任者(試用中だけログインできる)
    @organization.update!(trial_started_at: 20.days.ago, trial_ends_at: 3.days.from_now)
    sign_in_as users(:two)
    post plan_choice_path, params: { choice: "free" }
    assert_redirected_to root_path
    assert_nil @organization.reload.plan_choice
  end

  test "支払い・法人の申し込み・ログアウトなどの画面では選ぶ画面へ移さず、先読みでは出したことにしない" do
    sign_in_as users(:one)
    get billing_path
    assert_response :success
    get apply_path(type: "corporate")
    assert_response :success
    get rotation_path, headers: { "Sec-Purpose" => "prefetch" }
    assert_response :success
    get plan_choice_path, headers: { "Sec-Purpose" => "prefetch" }
    assert_nil @organization.reload.plan_choice_shown_at
  end
end
