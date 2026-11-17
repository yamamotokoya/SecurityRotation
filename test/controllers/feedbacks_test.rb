require "test_helper"

# 使っている人の声(Feedback の先頭): 「使ってみてどうですか」の欄を出す相手・送る・閉じる・運営者への知らせ・/numbers
class FeedbacksTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  BROWSER = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"

  setup do
    @organization = organizations(:one)
    # 申し込んだ日 = 試用の終わる日の30日前。今日が申し込みから7日目になるようにする
    start_personal(@organization, day: 7)
  end

  # 今日が申し込んだ日から day 日目(申し込んだ日が1日目)になる個人プランの会社にする
  def start_personal(organization, day:)
    signup_at = Time.current.beginning_of_day + 10.hours - (day - 1).days
    organization.update!(plan: "personal", trial_ends_at: signup_at + Organization::TRIAL_DAYS.days)
  end

  def feedback_card_shown? = css_select("#feedback").any?

  test "個人プランの管理者には、申し込みから7日目から、配置と時間割の画面のいちばん下に欄が出る" do
    sign_in_as users(:one)
    get rotation_path
    assert_response :success
    assert_select "#feedback", text: /ローテポンを使ってみて、どうですか/
    assert_select "#feedback textarea[name='feedback[body]'][maxlength='500']"
    assert_select "#feedback input[type=checkbox][name='feedback[contact_ok]']"
    assert_select "#feedback .btn-primary", count: 0 # この欄のボタンはオレンジにしない
    assert_select "#feedback", text: /紹介ページに載せ/, count: 0
    get board_rotation_groups_path
    assert_select "#feedback"
  end

  test "6日目まで・現場の責任者・法人・complimentary・試用の日の無い会社には出さない" do
    start_personal(@organization, day: 6)
    sign_in_as users(:one)
    get rotation_path
    assert_not feedback_card_shown?

    start_personal(@organization, day: 40) # 無料プランになってからも出す
    get rotation_path
    assert feedback_card_shown?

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
    @organization.update!(plan: "personal", trial_ends_at: nil)
    get rotation_path
    assert_not feedback_card_shown?
  end

  test "送ると保存して運営者にメールし、「ありがとうございます」を出す。そのあとは欄を出さず、2回目は受け付けない" do
    sign_in_as users(:one)
    assert_difference -> { Feedback.unscoped.count }, 1 do
      assert_enqueued_emails 1 do
        post feedbacks_path, params: { feedback: { body: "  休憩の回し方を考える時間が減った\r\n助かる  ", contact_ok: "1" } },
             headers: { "HTTP_REFERER" => board_rotation_groups_url }
      end
    end
    assert_redirected_to board_rotation_groups_url
    follow_redirect!
    assert_includes response.body, "ありがとうございます"
    assert_not feedback_card_shown?

    feedback = Feedback.unscoped.last
    assert_equal "休憩の回し方を考える時間が減った\n助かる", feedback.body
    assert feedback.contact_ok?
    assert_equal @organization, feedback.organization
    assert_equal users(:one), feedback.user
    assert_equal "one@example.com", feedback.email_address
    assert_equal "trial", feedback.plan_status
    assert_equal 7, feedback.days_since_signup

    assert_no_difference -> { Feedback.unscoped.count } do
      post feedbacks_path, params: { feedback: { body: "もう一度" } }
    end
    assert_response :not_found
  end

  test "空・500字を超える一言は受け付けない。改行は1字に数える" do
    sign_in_as users(:one)
    assert_no_difference -> { Feedback.unscoped.count } do
      post feedbacks_path, params: { feedback: { body: "   " } }
      post feedbacks_path, params: { feedback: { body: "あ" * 501 } }
    end
    assert_equal "一言は500字までで書いてください。", flash[:alert]
    assert_difference -> { Feedback.unscoped.count }, 1 do
      post feedbacks_path, params: { feedback: { body: ("あ" * 249) + "\r\n" + ("い" * 250) } }
    end
  end

  test "欄を出す相手でない人は送れない(ログインしていない・責任者・法人・6日目まで)" do
    post feedbacks_path, params: { feedback: { body: "ログインせずに" } }
    assert_redirected_to new_session_path

    sign_in_as users(:two)
    post feedbacks_path, params: { feedback: { body: "責任者から" } }
    assert_response :not_found

    start_personal(@organization, day: 6)
    sign_in_as users(:one)
    post feedbacks_path, params: { feedback: { body: "6日目" } }
    assert_response :not_found
    assert_equal 0, Feedback.unscoped.count
  end

  test "閉じると以後出さず、送ることもできない" do
    sign_in_as users(:one)
    post dismiss_feedbacks_path, headers: { "HTTP_REFERER" => rotation_url }
    assert_redirected_to rotation_url
    assert users(:one).reload.feedback_dismissed_at.present?
    get rotation_path
    assert_not feedback_card_shown?
    post feedbacks_path, params: { feedback: { body: "閉じたあと" } }
    assert_response :not_found
  end

  test "会社をまたがない: 送った会社のものとして残り、ほかの会社の画面の範囲には入らない。会社を指定しても無視する" do
    other = organizations(:other)
    start_personal(other, day: 10)
    other_admin = other.users.create!(email_address: "other-admin@example.com", password: "password1", role: "admin")
    sign_in_as other_admin, site: sites(:other)
    post feedbacks_path, params: { feedback: { body: "別の会社から", organization_id: @organization.id }, organization_id: @organization.id }
    feedback = Feedback.unscoped.find_by!(body: "別の会社から")
    assert_equal other, feedback.organization

    Current.set(site: sites(:one)) do
      assert_not Feedback.exists?(feedback.id)
    end
    # 別の会社の管理者が送っても、この会社の管理者の欄は出たまま
    sign_in_as users(:one)
    get rotation_path
    assert feedback_card_shown?
  end

  test "運営者へのメール: 会社名・プラン・日数・一言・連絡してよいか・アドレス。連絡してよいときだけ返信が本人に届く" do
    sign_in_as users(:one)
    perform_enqueued_jobs do
      post feedbacks_path, params: { feedback: { body: "<script>alert(1)</script>スタッフの登録で迷った", contact_ok: "1" } }
    end
    mail = ActionMailer::Base.deliveries.last
    assert_equal [ CorporateApplicationMailer::OPERATOR_EMAIL ], mail.to
    assert_equal [ "one@example.com" ], mail.reply_to
    assert_includes mail.subject, "会社1"
    text = mail.text_part.body.to_s
    [ "会社1", "お試し中", "7日目", "スタッフの登録で迷った", "one@example.com", "メールで連絡してよい）: はい" ].each { |s| assert_includes text, s }
    html = mail.html_part.body.to_s
    assert_not_includes html, "<script>"
    assert_includes html, "&lt;script&gt;"

    Feedback.unscoped.delete_all
    perform_enqueued_jobs do
      post feedbacks_path, params: { feedback: { body: "連絡はいらない" } }
    end
    mail = ActionMailer::Base.deliveries.last
    assert_nil mail.reply_to # 返信しても本人には届かない(送り元の no-reply へ)
    assert_includes mail.text_part.body.to_s, "メールで連絡してよい）: いいえ"
  end

  test "/numbers: 運営者だけに、期間に届いた声を新しい順で出す。一言は文字のまま(HTML にしない)" do
    other = organizations(:other)
    Feedback.unscoped.create!(organization: @organization, user: users(:one), email_address: "one@example.com",
                              body: "前の声", plan_status: "trial", days_since_signup: 8, created_at: 2.days.ago)
    Feedback.unscoped.create!(organization: other, email_address: "x@example.com", contact_ok: true,
                              body: "<img src=x onerror=alert(1)>新しい声", plan_status: "free", days_since_signup: 35)
    Feedback.unscoped.create!(organization: other, email_address: "y@example.com",
                              body: "期間の外の声", plan_status: "free", created_at: 60.days.ago)

    sign_in_as users(:one)
    get funnel_path, headers: { "User-Agent" => BROWSER }
    assert_response :not_found

    users(:one).update!(operator: true)
    get funnel_path, headers: { "User-Agent" => BROWSER }
    assert_response :success
    assert_select "#funnel-feedback", text: "使っている人の声"
    items = css_select(".funnel-feedback")
    assert_equal 2, items.size
    assert_includes items[0].text, "新しい声"
    assert_includes items[0].text, "別の会社"
    assert_includes items[0].text, "連絡してよい"
    assert_includes items[0].text, "x@example.com"
    assert_includes items[1].text, "前の声"
    assert_includes items[1].text, "連絡は希望なし"
    assert_not_includes response.body, "<img src=x"
    assert_not_includes response.body, "期間の外の声"
  end

  test "ユーザーを消しても声は残る" do
    feedback = Feedback.unscoped.create!(organization: @organization, user: users(:one), email_address: "one@example.com",
                                         body: "残る声", plan_status: "trial")
    users(:one).destroy!
    assert_nil feedback.reload.user_id
    assert_equal "one@example.com", feedback.email_address
  end
end
