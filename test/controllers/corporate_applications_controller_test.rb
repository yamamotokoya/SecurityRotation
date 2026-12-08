require "test_helper"

class CorporateApplicationsControllerTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  def apply_params(**overrides)
    { applicant_type: "corporate",
      corporate_application: { company_name: "○○警備", office_name: "東京支社", contact_name: "山田", email_address: "Boss@Example.com",
                               phone: "", billing_cycle: "yearly", payment_method: "invoice", industry: "警備",
                               daily_attendance: "30人", current_account_email: users(:one).email_address, message: "", hp_check: "" }.merge(overrides) }
  end

  test "ログインしなくても申し込みの画面が開き、個人と法人を選べる" do
    get apply_url
    assert_response :success
    assert_select "input[type=radio][name=applicant_type][value=personal]"
    assert_select "input[type=radio][name=applicant_type][value=corporate]"
    # 個人プラン(月額)の新規受付は終了(2026-12-08)。金額・年払いの値引きも出さない
    assert_no_match "個人プラン", response.body
    assert_no_match "月#{Organization::MONTHLY_PRICE_YEN}円", response.body
    assert_no_match "初年度", response.body
  end

  setup do
    # 書かれたアカウント(users(:one))の会社は、個人プランを払っている
    organizations(:one).update!(plan: "personal", trial_ends_at: 1.day.ago, subscription_status: "active")
  end

  def mails_for(application)
    ActionMailer::Base.deliveries.last(2).partition { |m| m.to == [ CorporateApplicationMailer::OPERATOR_EMAIL ] }.map(&:first)
  end

  test "法人で申し込むと受付が残り、運営者と申し込んだ人にメールが届き、受付の画面へ移る" do
    assert_difference("CorporateApplication.count", 1) do
      assert_emails 2 do
        perform_enqueued_jobs { post apply_url, params: apply_params(message: "<b>質問</b>です") }
      end
    end
    assert_redirected_to apply_thanks_url

    application = CorporateApplication.last
    assert_equal "boss@example.com", application.email_address
    assert application.switch_discount?

    operator_mail, applicant_mail = mails_for(application)
    assert_equal [ "boss@example.com" ], operator_mail.reply_to
    operator_text = operator_mail.text_part.body.to_s
    assert_match "東京支社", operator_text
    assert_match "プラン: personal", operator_text
    assert_match "支払いの状態: active", operator_text
    assert_match "現場の数: #{organizations(:one).sites.count}", operator_text
    assert_match "ユーザーの数: #{organizations(:one).users.count}", operator_text
    assert_match "お支払い中）: ○", operator_text
    assert_match "organizations:corporate[#{organizations(:one).id}]", operator_text
    # HTML 版でも、書かれたタグは効かない
    assert_includes operator_mail.html_part.body.to_s, "&lt;b&gt;質問&lt;/b&gt;"

    # 申し込んだ人へのメールは、受付番号と決まった文だけ。入力された文面は載せず、値引きも約束しない
    assert_equal [ "boss@example.com" ], applicant_mail.to
    applicant_text = applicant_mail.text_part.body.to_s
    assert_match "受付番号: #{application.id}", applicant_text
    # 値引きの文の有る無しで、他人が個人プランを払っているかが分からないよう、受付のメールには値引きを書かない
    assert_no_match "値引き", applicant_text + applicant_mail.html_part.body.to_s
    %w[○○警備 東京支社 山田 質問].each { |text| assert_no_match text, applicant_text + applicant_mail.html_part.body.to_s }

    follow_redirect!
    assert_match "2営業日以内にご連絡します", response.body
  end

  test "値引きの対象は、年払いで、書かれたアカウントの会社が個人プランを実際に払っているときだけ" do
    organization = organizations(:one)
    {
      { billing_cycle: "yearly", status: "active" } => true,
      { billing_cycle: "yearly", status: "past_due" } => true,
      { billing_cycle: "monthly", status: "active" } => false,
      { billing_cycle: "yearly", status: "trialing" } => false,
      { billing_cycle: "yearly", status: nil } => false,
      { billing_cycle: "yearly", status: "canceled" } => false
    }.each do |attrs, expected|
      organization.update!(subscription_status: attrs[:status])
      application = CorporateApplication.new(billing_cycle: attrs[:billing_cycle], current_account_email: users(:one).email_address)
      assert_equal expected, application.switch_discount?, attrs.inspect
    end

    organization.update!(plan: "corporate", subscription_status: "active")
    assert_not CorporateApplication.new(billing_cycle: "yearly", current_account_email: users(:one).email_address).switch_discount?
    assert_not CorporateApplication.new(billing_cycle: "yearly", current_account_email: "nobody@example.com").switch_discount?
  end

  test "条件を満たさなければ、運営者あてのメールに×と出る" do
    organizations(:one).update!(subscription_status: nil, trial_ends_at: 3.days.from_now)
    perform_enqueued_jobs { post apply_url, params: apply_params }
    operator_mail, = mails_for(CorporateApplication.last)
    assert_match "お支払い中）: ×", operator_mail.text_part.body.to_s
  end

  test "1行の項目は、改行や余計な空白を除いて残す" do
    post apply_url, params: apply_params(company_name: " ○○\r\n警備 ", office_name: "東京\n支社", phone: "03-0000\n-0000",
                                         current_account_email: " ONE@example.com\n")
    application = CorporateApplication.last
    assert_equal "○○ 警備", application.company_name
    assert_equal "東京 支社", application.office_name
    assert_equal "03-0000 -0000", application.phone
    assert_equal "one@example.com", application.current_account_email
  end

  test "法人の入力欄には required を付けず、空のまま「個人」を選んで送っても止まらない" do
    get apply_url
    assert_select "[data-applicant-type-target=corporate] [required]", count: 0

    post apply_url, params: { applicant_type: "personal", corporate_application: { company_name: "", office_name: "", contact_name: "", email_address: "" } }
    assert_redirected_to apply_url(type: "personal")
  end

  test "個人を選んで送ると、入力は残さず個人の申し込みへ案内する" do
    assert_no_difference("CorporateApplication.count") do
      post apply_url, params: apply_params.merge(applicant_type: "personal")
    end
    assert_redirected_to apply_url(type: "personal")

    follow_redirect!
    assert_match "お試しは、この場で始められます", response.body
    assert_select "a[href=?]", signup_path
  end

  test "ログイン中に「まず無料で試す」を選ぶと、無料・お試しの会社には法人を選ぶよう案内し、カードの登録(個人プラン)は案内しない" do
    sign_in_as users(:one)
    { 3.days.from_now => "お試し中で使えています", 1.day.ago => "無料プランで使えています" }.each do |ends_at, text|
      organizations(:one).update!(plan: "personal", subscription_status: nil, trial_ends_at: ends_at)
      get apply_url(type: "personal")
      assert_match text, response.body
      assert_match "「法人」を選んで申し込んでください", response.body
      assert_no_match "カードを登録すると", response.body
      assert_no_match "月#{Organization::MONTHLY_PRICE_YEN}円", response.body
      assert_no_match "初年度", response.body
      assert_select "[data-applicant-type-target=personal] a[href=?]", billing_path, count: 0
    end
  end

  test "ログイン中に個人を選んでも、支払い済み・法人・上限なしの会社には、今の状態に合った案内だけを出す" do
    sign_in_as users(:one)
    { { plan: "personal", subscription_status: "active" } => "個人プランはお支払い済みです",
      { plan: "corporate" } => "法人プランで使えています",
      { plan: "complimentary" } => "上限なしで使えています" }.each do |attrs, text|
      organizations(:one).update!(**attrs)
      get apply_url(type: "personal")
      assert_match text, response.body
      assert_no_match "カードを登録すると", response.body
    end
  end

  test "必須の項目が無ければ残さずにエラーを出す" do
    assert_no_difference("CorporateApplication.count") do
      assert_no_emails do
        post apply_url, params: apply_params(company_name: "", office_name: "", email_address: "abc")
      end
    end
    assert_response :unprocessable_content
    assert_match "会社名を入れてください", response.body
    assert_match "事業所名を入れてください", response.body
    assert_match "メールアドレスの形が正しくありません", response.body
  end

  test "見えない入力欄に何か入っていたら、受付の画面に見せて何も残さず、ログに書く" do
    logged = []
    Rails.logger.stub(:info, ->(message = nil) { logged << message }) do
      assert_no_difference("CorporateApplication.count") do
        assert_no_emails { post apply_url, params: apply_params(hp_check: "http://spam") }
      end
    end
    assert_redirected_to apply_thanks_url
    assert logged.any? { |message| message.to_s.include?("見えない入力欄") }
  end

  test "送る回数が多すぎると止める" do
    CorporateApplicationsController.cache_store.stub(:increment, 6) do
      assert_no_difference("CorporateApplication.count") { post apply_url, params: apply_params }
    end
    assert_redirected_to apply_url
    assert_match "回数が多すぎます", flash[:alert]
  end

  test "法人の申し込みの上に、まだ試していない人へお試しのリンクを出す(ログイン中・お試しが閉じているときは出さない)" do
    get apply_url(type: "corporate")
    assert_select ".apply-trial-hint a[href=?]", signup_path, text: "#{Organization.trial_label}の無料お試し"
    assert_select ".apply-trial-hint", text: /まだ試していない方は、先に.*から始められます（法人の機能も使えます）。/

    Rails.env.stub(:production?, true) do
      ENV.delete("SIGNUP_ENABLED")
      get apply_url(type: "corporate")
    end
    assert_response :success
    assert_select "[data-applicant-type-target=corporate] h3", text: "法人プランの申し込み"
    assert_select ".apply-trial-hint", count: 0

    sign_in_as users(:one)
    get apply_url(type: "corporate")
    assert_response :success
    assert_select ".apply-trial-hint", count: 0
  end
end
