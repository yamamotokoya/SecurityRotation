require "test_helper"

# 申し込みの来た元(はじめて来たときの入口。FirstTouch の先頭)
class FirstTouchTest < ActionDispatch::IntegrationTest
  BROWSER = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

  setup { VisitorMemory.reset! }
  teardown { VisitorMemory.reset! }

  def visit(path, ua: BROWSER, referer: nil, headers: {})
    headers = { "User-Agent" => ua, **headers }
    headers["Referer"] = referer if referer
    get path, headers:
  end

  def sign_up!(email = "new@example.com")
    cookies.delete("session_id")
    post signup_path, params: { signup: { email_address: email, password: "password123", terms_agreed: "1", website: "" } },
                      headers: { "User-Agent" => BROWSER }
    User.find_by!(email_address: email).organization
  end

  def apply!
    post apply_path, params: { applicant_type: "corporate",
                               corporate_application: { company_name: "○○警備", office_name: "東京支社", contact_name: "山田",
                                                        email_address: "boss@example.com", billing_cycle: "monthly",
                                                        payment_method: "invoice", hp_check: "" } },
                     headers: { "User-Agent" => BROWSER }
    CorporateApplication.last
  end

  test "utm_source があればそれを、最初に開いたページと一緒に、個人の申し込みの会社に残す" do
    visit "/guide?utm_source=TikTok", referer: "https://www.google.com/search?q=secret"
    visit "/?utm_source=x"
    visit "/signup"
    organization = sign_up!
    assert_equal "tiktok", organization.first_touch_source, "最初の1回を上書きしない"
    assert_equal "guide", organization.first_touch_page
  end

  test "動画ごとの印(utm_content)も残し、個人・法人の申し込みに写す。一覧では「X / v3」と出す" do
    visit "/?utm_source=x&utm_content=v3"
    visit "/event?utm_source=threads&utm_content=event1"
    organization = sign_up!
    assert_equal [ "x", "landing", "v3" ], [ organization.first_touch_source, organization.first_touch_page, organization.first_touch_content ]
    application = apply!
    assert_equal "v3", application.first_touch_content
    assert_equal "X / v3", FirstTouch.source_with_content_label("x", "v3")
    assert_equal "X", FirstTouch.source_with_content_label("x", nil)
    assert_equal "不明", FirstTouch.source_with_content_label(nil, nil)
  end

  test "決まりに合わない utm_content は残さない(来た元は残す)" do
    visit "/?utm_source=x&utm_content=%E5%8B%95%E7%94%BB"
    organization = sign_up!
    assert_equal "x", organization.first_touch_source
    assert_nil organization.first_touch_content
  end

  test "utm_source が無ければ来る前のサイトの名前だけを残す(路地・クエリ・IP は残さない)" do
    visit "/", referer: "https://www.youtube.com/shorts/abc?si=xyz"
    organization = sign_up!
    assert_equal "youtube.com", organization.first_touch_source
    assert_equal "landing", organization.first_touch_page

    cookies_value = cookies[:first_touch].to_s
    assert_no_match(/shorts|xyz|203\.0\.113/, cookies_value)
  end

  test "記事から来て法人で申し込むと、法人の申し込みにも残す" do
    article = GuideArticle.all.first
    visit "#{article.path}?utm_source=threads"
    application = apply!
    assert_equal "threads", application.first_touch_source
    assert_equal article.visit_page, application.first_touch_page
  end

  test "サイト内から来たとき・ロボット・先読みでは残さず、次に外から来たときに残す" do
    visit "/", referer: "https://app.rotepon.com/session/new"
    visit "/", ua: "Googlebot/2.1", referer: "https://x.com/"
    visit "/", referer: "https://t.co/abc", headers: { "Sec-Purpose" => "prefetch" }
    assert cookies[:first_touch].blank?

    visit "/for-company", referer: "https://line.me/R/xx"
    organization = sign_up!
    assert_equal "line.me", organization.first_touch_source
    assert_equal "for_company", organization.first_touch_page
  end

  test "Cookie が無ければ来た元は空(一覧では「不明」)。ログインしたまま法人で申し込むと、その会社の値を写す" do
    organization = sign_up!
    assert_nil organization.first_touch_source

    organizations(:one).update!(first_touch_source: "instagram", first_touch_page: "landing")
    sign_in_as users(:one)
    application = apply!
    assert_equal "instagram", application.first_touch_source
  end

  test "Cookie の中身を書き換えても(署名が合わなければ)使わない" do
    cookies[:first_touch] = { source: "evil", page: "landing" }.to_json
    organization = sign_up!
    assert_nil organization.first_touch_source
  end

  test "運営者の申し込みの一覧に「来た元」を出す。分からないときは「不明」" do
    visit "/?utm_source=x"
    with_touch = sign_up!("touch@example.com")
    cookies.delete("first_touch")
    unknown = sign_up!("unknown@example.com")
    application = CorporateApplication.create!(company_name: "A警備", office_name: "本社", contact_name: "佐藤", email_address: "a@example.com",
                                               billing_cycle: "monthly", payment_method: "invoice", first_touch_source: "google",
                                               first_touch_page: GuideArticle.all.first.visit_page)

    users(:one).update!(operator: true)
    sign_in_as users(:one)
    get operator_signups_path
    assert_response :success
    assert_select "#organization-#{with_touch.id} .signup-first-touch", text: /来た元\s*X（最初に開いたのは紹介ページ）/
    assert_select "#organization-#{unknown.id} .signup-first-touch dd", text: "不明"
    assert_select "#application-#{application.id} .signup-first-touch", text: /Google.*記事「#{Regexp.escape(GuideArticle.all.first.title)}」/
  end
end
