require "test_helper"

# 試用のアンケート(Feedback の先頭): 出す相手・答える・試用を延ばす・閉じる・運営者への知らせ・/numbers
class FeedbacksTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper
  include ActiveJob::TestHelper

  BROWSER = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"
  ANSWERS = { time_saved: "less", daily_headcount: "11_20", site_kind: "facility", next_plan: "corporate" }.freeze

  setup do
    @organization = organizations(:one)
    start_personal(@organization, day: 10)
  end

  # 今日が申し込んだ日から day 日目(申し込んだ日が1日目)になる個人プランの会社にする(試用は14日目の終わりまで)
  def start_personal(organization, day:, trial_days: Organization::TRIAL_DAYS)
    signup_date = Date.current - (day - 1)
    organization.reload.update!(plan: "personal", trial_started_at: signup_date.in_time_zone + 10.hours,
                         trial_ends_at: Organization.trial_end_for(signup_date, trial_days), trial_extended_at: nil)
  end

  def answer!(extra = {})
    post feedbacks_path, params: { feedback: ANSWERS.merge(extra) }
  end

  def feedback_card_shown? = css_select("#feedback").any?

  test "個人プランの管理者には、10日目から、配置と時間割の画面のいちばん下にアンケートへの案内と、上の帯に延長の案内が出る" do
    sign_in_as users(:one)
    get rotation_path
    assert_response :success
    assert_select "#feedback", text: /使ってみてのアンケート/
    assert_select "#feedback a[href=?]", new_feedback_path
    assert_select "#feedback .btn-primary", count: 0 # この欄のボタンはオレンジにしない
    extended_end = Organization.trial_end_for(Date.current - 9, 28).to_date
    assert_select ".account-notice a[href=?]", new_feedback_path, text: /#{extended_end.month}月#{extended_end.day}日.*まで延びます/
    get board_rotation_groups_path
    assert_select "#feedback"
  end

  test "アンケートの画面: 選ぶ質問4つ・一言・載せてよいか・連絡してよいか。オレンジは「答えを送る」だけ" do
    sign_in_as users(:one)
    get new_feedback_path
    assert_response :success
    Feedback::QUESTIONS.each do |key, question|
      assert_select "fieldset legend", text: /#{question[:label]}/
      assert_select "input[type=radio][name='feedback[#{key}]']", question[:choices].size
    end
    assert_select "textarea[name='feedback[body]'][maxlength='500']"
    assert_select "textarea[name='feedback[body]'][required]", count: 0 # 一言は任意
    assert_select "input[type=checkbox][name='feedback[publish_ok]']"
    assert_select "input[type=checkbox][name='feedback[contact_ok]']"
    assert_select ".btn-primary", 1
    assert_select ".btn-primary[value=?]", "答えを送る"
    assert_select ".survey-offer", text: /延びるのは1回だけ/
    # 言葉の決まり(人に「置く」は使わない・隊員→スタッフ)
    assert_no_match(/隊員|ポスト|巡回順/, response.body)
  end

  test "9日目まで・現場の責任者・法人・complimentary・試用の日の無い会社・見本には出さない。無料プランになってからも出す(延長の案内は出さない)" do
    start_personal(@organization, day: 9)
    sign_in_as users(:one)
    get rotation_path
    assert_not feedback_card_shown?
    get new_feedback_path
    assert_response :not_found

    start_personal(@organization, day: 40)
    @organization.update!(plan_choice_shown_at: 1.day.ago) # 選ぶ画面はもう出した
    get rotation_path
    assert feedback_card_shown?
    assert_select "#feedback", text: /延びます/, count: 0

    start_personal(@organization, day: 10)
    sign_in_as users(:two) # 現場の責任者
    get rotation_path
    assert_not feedback_card_shown?

    sign_in_as users(:one)
    @organization.update!(plan: "corporate")
    get rotation_path
    assert_not feedback_card_shown?
    @organization.update!(plan: "complimentary")
    get rotation_path
    assert_not feedback_card_shown?
    @organization.update!(plan: "personal", trial_ends_at: nil, trial_started_at: nil)
    get rotation_path
    assert_not feedback_card_shown?
    start_personal(@organization, day: 10)
    @organization.update!(demo_expires_at: 1.hour.from_now)
    assert_not Feedback.prompt_for?(users(:one).reload)
  end

  test "試用中に答えると保存して試用を28日目の終わりまで延ばし、運営者にメールする。そのあとは欄を出さず、2回目は受け付けない" do
    sign_in_as users(:one)
    signup_date = Date.current - 9
    assert_difference -> { Feedback.unscoped.count }, 1 do
      assert_enqueued_emails 1 do
        answer!(body: "  休憩の回し方を考える時間が減った\r\n助かる  ", contact_ok: "1", publish_ok: "1")
      end
    end
    assert_redirected_to rotation_path
    @organization.reload
    assert_equal Organization.trial_end_for(signup_date, 28), @organization.trial_ends_at
    assert_equal "23:59:59", @organization.trial_ends_at.strftime("%H:%M:%S")
    assert @organization.trial_extended_at.present?
    follow_redirect!
    end_date = @organization.trial_ends_at.to_date
    assert_includes response.body, "試用を#{end_date.month}月#{end_date.day}日"
    assert_not feedback_card_shown?
    assert_select ".account-notice", text: /まで延びます/, count: 0

    feedback = Feedback.unscoped.last
    assert_equal "休憩の回し方を考える時間が減った\n助かる", feedback.body
    assert feedback.contact_ok?
    assert feedback.publish_ok?
    assert feedback.trial_extended?
    assert_equal "less", feedback.time_saved
    assert_equal "facility", feedback.site_kind
    assert_equal @organization, feedback.organization
    assert_equal users(:one), feedback.user
    assert_equal "trial", feedback.plan_status
    assert_equal 10, feedback.days_since_signup

    assert_no_difference -> { Feedback.unscoped.count } do
      answer!(body: "もう一度")
    end
    assert_response :not_found
    assert_equal Organization.trial_end_for(signup_date, 28), @organization.reload.trial_ends_at # 2回は延びない
  end

  test "選ぶ質問が欠けていると保存せず、延ばさず、画面に戻す。一言は空でもよく、500字を超えると受け付けない" do
    sign_in_as users(:one)
    ends_at = @organization.trial_ends_at
    assert_no_difference -> { Feedback.unscoped.count } do
      post feedbacks_path, params: { feedback: ANSWERS.except(:site_kind) }
      assert_response :unprocessable_entity
      assert_select ".survey-question.has-error legend", text: /どんな現場/
      post feedbacks_path, params: { feedback: ANSWERS.merge(next_plan: "<script>") }
      assert_response :unprocessable_entity
      answer!(body: "あ" * 501)
      assert_response :unprocessable_entity
    end
    assert_equal ends_at, @organization.reload.trial_ends_at
    assert_nil @organization.trial_extended_at

    assert_difference -> { Feedback.unscoped.count }, 1 do
      answer!(body: ("あ" * 249) + "\r\n" + ("い" * 250))
    end
  end

  test "一言なしでも答えられる" do
    sign_in_as users(:one)
    assert_difference -> { Feedback.unscoped.count }, 1 do
      answer!
    end
    assert_nil Feedback.unscoped.last.body
  end

  test "試用が終わってから答えても延ばさない(猶予なし)。前の決まり(30日)の会社も延ばさない" do
    start_personal(@organization, day: 15)
    sign_in_as users(:one)
    assert_not @organization.in_trial?
    ends_at = @organization.trial_ends_at
    answer!
    assert_redirected_to rotation_path
    assert_equal ends_at, @organization.reload.trial_ends_at
    assert_nil @organization.trial_extended_at
    assert_not Feedback.unscoped.last.trial_extended?
    assert_equal "free", Feedback.unscoped.last.plan_status

    Feedback.unscoped.delete_all
    start_personal(@organization, day: 10, trial_days: 30)
    ends_at = @organization.trial_ends_at
    get rotation_path
    assert_select ".account-notice", text: /まで延びます/, count: 0
    answer!
    assert_equal ends_at, @organization.reload.trial_ends_at
  end

  test "14日目の終わりまでなら延ばせる" do
    start_personal(@organization, day: 14)
    travel_to Date.current.in_time_zone.change(hour: 23, min: 59, sec: 0) do
      sign_in_as users(:one)
      answer!
      assert @organization.reload.trial_extended_at.present?
    end
  end

  test "支払いを登録していれば Stripe の試用の終わりをずらすジョブを動かす。未登録なら動かさない" do
    sign_in_as users(:one)
    assert_no_enqueued_jobs(only: StripeTrialExtensionJob) { answer! }

    Feedback.unscoped.delete_all
    start_personal(@organization, day: 11)
    @organization.update!(stripe_subscription_id: "sub_test_1", subscription_status: "trialing")
    assert_enqueued_with(job: StripeTrialExtensionJob, args: [ @organization ]) { answer! }
  end

  test "閉じると以後出さず、答えることもできない" do
    sign_in_as users(:one)
    post dismiss_feedbacks_path, headers: { "HTTP_REFERER" => rotation_url }
    assert_redirected_to rotation_url
    assert users(:one).reload.feedback_dismissed_at.present?
    get rotation_path
    assert_not feedback_card_shown?
    assert_select ".account-notice", text: /まで延びます/, count: 0
    answer!
    assert_response :not_found
    assert_nil @organization.reload.trial_extended_at
  end

  test "ログインしていない人・責任者は答えられない" do
    post feedbacks_path, params: { feedback: ANSWERS }
    assert_redirected_to new_session_path

    sign_in_as users(:two)
    post feedbacks_path, params: { feedback: ANSWERS }
    assert_response :not_found
    assert_equal 0, Feedback.unscoped.count
    assert_nil @organization.reload.trial_extended_at
  end

  test "会社をまたがない: 答えた人の会社だけを延ばし、会社を指定しても無視する" do
    other = organizations(:other)
    start_personal(other, day: 10)
    other_admin = other.users.create!(email_address: "other-admin@example.com", password: "password1", role: "admin")
    sign_in_as other_admin, site: sites(:other)
    post feedbacks_path, params: { feedback: ANSWERS.merge(body: "別の会社から", organization_id: @organization.id), organization_id: @organization.id }
    feedback = Feedback.unscoped.find_by!(body: "別の会社から")
    assert_equal other, feedback.organization
    assert other.reload.trial_extended_at.present?
    assert_nil @organization.reload.trial_extended_at

    Current.set(site: sites(:one)) do
      assert_not Feedback.exists?(feedback.id)
    end
    sign_in_as users(:one)
    get rotation_path
    assert feedback_card_shown?
  end

  test "運営者へのメール: 答え・一言・載せてよいか・連絡してよいか・延ばしたか。連絡してよいときだけ返信が本人に届く" do
    sign_in_as users(:one)
    perform_enqueued_jobs do
      answer!(body: "<script>alert(1)</script>スタッフの登録で迷った", contact_ok: "1", publish_ok: "1")
    end
    mail = ActionMailer::Base.deliveries.last
    assert_equal [ CorporateApplicationMailer::OPERATOR_EMAIL ], mail.to
    assert_equal [ "one@example.com" ], mail.reply_to
    assert_includes mail.subject, "会社1"
    text = mail.text_part.body.to_s
    [ "会社1", "お試し中", "10日目", "スタッフの登録で迷った", "one@example.com", "少し減った", "11〜20人", "常駐の施設警備",
      "紹介ページに載せてよい: はい", "メールで連絡してよい）: はい", "試用を" ].each { |s| assert_includes text, s }
    html = mail.html_part.body.to_s
    assert_not_includes html, "<script>"
    assert_includes html, "&lt;script&gt;"

    Feedback.unscoped.delete_all
    perform_enqueued_jobs { answer! }
    mail = ActionMailer::Base.deliveries.last
    assert_nil mail.reply_to
    assert_includes mail.text_part.body.to_s, "メールで連絡してよい）: いいえ"
    assert_includes mail.text_part.body.to_s, "（なし）"
  end

  test "/numbers: 運営者だけに、期間に届いた答えを新しい順で出す。一言は文字のまま(HTML にしない)。前の一言だけの行も出す" do
    other = organizations(:other)
    Feedback.unscoped.create!(organization: @organization, user: users(:one), email_address: "one@example.com",
                              body: "前の声", plan_status: "trial", days_since_signup: 8, created_at: 2.days.ago, **ANSWERS)
    Feedback.unscoped.insert_all([ { organization_id: other.id, email_address: "z@example.com", body: "一言だけの前の行",
                                     plan_status: "free", created_at: 3.days.ago, updated_at: 3.days.ago } ])
    Feedback.unscoped.create!(organization: other, email_address: "x@example.com", contact_ok: true, publish_ok: true, trial_extended: true,
                              body: "<img src=x onerror=alert(1)>新しい声", plan_status: "free", days_since_signup: 35, **ANSWERS)
    Feedback.unscoped.create!(organization: other, email_address: "y@example.com",
                              body: "期間の外の声", plan_status: "free", created_at: 60.days.ago, **ANSWERS)

    sign_in_as users(:one)
    get funnel_path, headers: { "User-Agent" => BROWSER }
    assert_response :not_found

    users(:one).update!(operator: true)
    get funnel_path, headers: { "User-Agent" => BROWSER }
    assert_response :success
    assert_select "#funnel-feedback", text: /試用のアンケート/
    assert_select "#funnel-survey", text: "試用のアンケートと延長"
    assert_select "#funnel-plan-choice", text: "試用のあとに選ぶ画面"
    items = css_select(".funnel-feedback")
    assert_equal 3, items.size
    assert_includes items[0].text, "新しい声"
    assert_includes items[0].text, "別の会社"
    assert_includes items[0].text, "連絡してよい"
    assert_includes items[0].text, "紹介ページに載せてよい"
    assert_includes items[0].text, "試用を延ばした"
    assert_includes items[0].text, "x@example.com"
    assert_includes items[1].text, "前の声"
    assert_includes items[1].text, "連絡は希望なし"
    assert_includes items[2].text, "一言だけの前の行"
    assert_not_includes response.body, "<img src=x"
    assert_not_includes response.body, "期間の外の声"
    # 答えの内訳(期間に届いた2件)
    assert_select ".funnel-answer", text: /少し減った\s*2件/
  end

  test "試用のあとの予定に、個人プランは選べない(2026-12-08 に受付終了)。前に届いた答えは言葉にして数える" do
    sign_in_as users(:one)
    get new_feedback_path
    assert_not_includes response.body, "個人プラン"
    assert_not_includes response.body, "#{Organization::MONTHLY_PRICE_YEN}円"
    assert_no_difference -> { Feedback.unscoped.count } do
      post feedbacks_path, params: { feedback: ANSWERS.merge(next_plan: "personal") }
      assert_response :unprocessable_entity
    end

    Feedback.unscoped.insert_all([ { organization_id: @organization.id, email_address: "old@example.com", plan_status: "trial",
                                     next_plan: "personal", created_at: Time.current, updated_at: Time.current } ])
    old = Feedback.unscoped.find_by!(email_address: "old@example.com")
    assert_includes old.answer_label(:next_plan), "受付終了"
    assert_equal 1, Funnel.new((Date.current - 6)..Date.current).answer_counts[:next_plan]["personal"]
  end

  test "ユーザーを消しても答えは残る" do
    feedback = Feedback.unscoped.create!(organization: @organization, user: users(:one), email_address: "one@example.com",
                                         body: "残る声", plan_status: "trial", **ANSWERS)
    users(:one).destroy!
    assert_nil feedback.reload.user_id
    assert_equal "one@example.com", feedback.email_address
  end
end
